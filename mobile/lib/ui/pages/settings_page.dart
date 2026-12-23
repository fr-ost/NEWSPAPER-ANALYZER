import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../boot.dart';
import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../services/device.dart';
import '../../services/notices.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/choice.dart';
import '../widgets/paper.dart';
import '../widgets/part_rule.dart';
import '../widgets/phone_watch.dart';

/// How the app looks, when it speaks up, and what it keeps on the phone.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with PhoneWatch {
  static const _themes = [(ThemeMode.system, S.setThemeSystem), (ThemeMode.light, S.setThemeLight), (ThemeMode.dark, S.setThemeDark)];
  static final _hours = [for (final (i, h) in Settings.eveningHours.indexed) (h, S.setEveningTimes[i])];

  Future<void> _chooseTheme() async {
    final settings = context.read<Settings>();
    final theme = await chooseOne(context, title: S.setTheme, options: _themes, selected: settings.themeMode);
    if (theme == null) return;
    settings.themeMode = theme;
    await Device.launchIn(theme.name);
  }

  Future<void> _chooseHour() async {
    final settings = context.read<Settings>();
    final hour = await chooseOne(context, title: S.setEveningTime, options: _hours, selected: settings.eveningHour);
    if (hour != null) settings.eveningHour = hour;
  }

  void _allow() => unawaited(ask(context.read<Notices>().allow));

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>(), p = context.palette;
    // A notice comes only if the reader wants it and the phone lets it
    // through. A switch is on only when both are true.
    final morning = phone?.morning ?? true, evening = phone?.evening ?? true;
    final daily = settings.dailyNotice, nightly = settings.eveningNotice, abroad = isAbroad(context.read<Library>().now);
    final go = Icon(Icons.arrow_forward, size: 20, color: p.green), pick = Icon(Icons.unfold_more, size: 20, color: p.green);
    final blocked = StatusBand(morning == evening ? S.setBlocked : S.setBlockedOne, action: S.btnTurnOn, onAction: _allow);
    return Scaffold(
      appBar: const TopBar(title: S.meSettings),
      body: !asked
          ? const SizedBox.shrink()
          : ListView(
              restorationId: 'settings',
              padding: EdgeInsets.only(top: 18, bottom: pageEnd(context)),
              children: [
                const TextSizeChooser(),
                ListRow(S.setTheme, note: _themes.firstWhere((t) => t.$1 == settings.themeMode).$2, trailing: pick, onTap: () => unawaited(_chooseTheme())),
                SwitchRow(
                  S.setDaily,
                  note: S.setDailyWhen(abroad: abroad),
                  value: daily && morning,
                  onChanged: (on) {
                    settings.dailyNotice = on;
                    if (on && !morning) _allow();
                  },
                ),
                _Fold(open: daily && !morning, child: blocked),
                SwitchRow(
                  S.setEvening,
                  note: S.setEveningSub,
                  value: nightly && evening,
                  onChanged: (on) {
                    settings.eveningNotice = on;
                    if (on && !evening) _allow();
                  },
                ),
                // Said once if it is true of both.
                _Fold(open: nightly && !evening && (morning || !daily), child: blocked),
                _Fold(
                  open: nightly && evening,
                  child: ListRow(
                    S.setEveningTime,
                    note: S.dhakaTime(_hours.firstWhere((h) => h.$1 == settings.eveningHour).$2, abroad: abroad),
                    trailing: pick,
                    onTap: () => unawaited(_chooseHour()),
                  ),
                ),
                ListRow(S.setNotifHelp, trailing: go, onTap: () => Go.of(context).help()),
                const PartRule(above: 26),
                const _Storage(),
                ListRow(S.setPrivacy, note: '${S.setPrivacySub} ${S.setPrivacyBackup}', trailing: go, onTap: () => Go.of(context).privacy()),
                ListRow(S.aboutContact, trailing: go, onTap: () => Go.of(context).contact()),
                ListRow(S.setLicences, trailing: go, onTap: () => Go.of(context).licences()),
                Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
                  child: Text(S.setVersion(bnDigits(context.read<Boot>().version)), style: Type.meta.copyWith(color: p.ink3)),
                ),
              ],
            ),
    );
  }
}

/// A row that comes and goes without a jerk.
class _Fold extends StatelessWidget {
  const _Fold({required this.open, required this.child});

  final bool open;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final row = open ? child : const SizedBox(width: double.infinity);
    return MediaQuery.disableAnimationsOf(context) ? row : AnimatedSize(duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic, alignment: Alignment.topCenter, child: row);
  }
}

/// What the editions take on the phone. Nothing to press: they are small, and
/// what is gone couldn't be searched or revised any more.
class _Storage extends StatefulWidget {
  const _Storage();

  @override
  State<_Storage> createState() => _StorageState();
}

class _StorageState extends State<_Storage> {
  late Future<int> _size;

  /// Runs again whenever the library changes.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _size = context.watch<Library>().size();
  }

  @override
  Widget build(BuildContext context) {
    final editions = context.select((Library l) => l.editions.where((e) => e.stored).length);
    return FutureBuilder(
      future: _size,
      // Until then an empty line keeps the place.
      builder: (context, size) => ListRow(S.setStorage, note: size.hasData ? S.setStorageMeta(editions, bnDigits((size.data! / (1 << 20)).toStringAsFixed(1))) : ' '),
    );
  }
}
