import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../services/device.dart';
import '../../services/notices.dart';
import '../theme.dart';
import '../widgets/bare_number.dart';
import '../widgets/bubble.dart';
import '../widgets/paper.dart';
import '../widgets/phone_watch.dart';
import '../widgets/story.dart';

/// What to do when no notification comes: step by step, each with how it
/// stands on this phone.
class HelpPage extends StatefulWidget {
  const HelpPage({super.key});

  @override
  State<HelpPage> createState() => _HelpPageState();
}

/// [fine] is null where only the reader can see how it stands.
typedef _Step = ({String text, bool? fine, String button, VoidCallback? onPressed});

class _HelpPageState extends State<HelpPage> with PhoneWatch {
  /// The step about the alarm is only for a phone that holds it back. It
  /// stays, filled in, once the reader has seen to it.
  bool _alarm = false;

  /// The phone lets through every notice the reader wants.
  bool _passes(Settings settings) => (!settings.dailyNotice || (phone?.morning ?? false)) && (!settings.eveningNotice || (phone?.evening ?? false));

  void _turnOn() {
    final settings = context.read<Settings>();
    if (!settings.eveningNotice) settings.dailyNotice = true;
    if (!_passes(settings)) unawaited(ask(context.read<Notices>().allow));
  }

  void _open(Future<bool> Function() page) => unawaited(
    ask(() async {
      if (!await page() && mounted) say(context, S.errSettings);
    }),
  );

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>(), maker = _makerOf(phone?.device.maker ?? ''), abroad = isAbroad(context.read<Library>().now);
    if (phone?.punctual == false) _alarm = true;
    final steps = <_Step>[
      (text: S.help1, fine: (settings.dailyNotice || settings.eveningNotice) && _passes(settings), button: S.btnTurnOn, onPressed: _turnOn),
      if (_alarm) (text: S.helpAlarm(abroad: abroad), fine: phone?.punctual ?? false, button: S.helpBtn, onPressed: () => unawaited(ask(context.read<Notices>().askPunctual))),
      (text: (phone?.device.sdk ?? 31) < 31 ? S.help2Old : S.help2, fine: phone?.device.free ?? false, button: S.helpBtn, onPressed: () => _open(Device.openBatterySettings)),
      if (maker != null) (text: maker.line, fine: null, button: S.helpBtn, onPressed: maker.ownPage ? () => _open(Device.openAppSettings) : null),
      (text: S.helpStopped, fine: null, button: '', onPressed: null),
    ];
    return Scaffold(
      appBar: const TopBar(title: S.setNotifHelp),
      body: !asked
          ? const SizedBox.shrink()
          : ListView(
              restorationId: 'help',
              padding: EdgeInsets.only(bottom: pageEnd(context)),
              children: [
                for (final (i, step) in steps.indexed) _StepRow(bnDigits(i + 1), step),
                Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
                  child: Text(S.helpNote, style: Type.excerpt.copyWith(color: context.palette.ink2)),
                ),
              ],
            ),
    );
  }
}

/// What the maker's own way of saving battery wants, for those that have one.
/// With [ownPage] the switch is on the phone's page about this app.
({String line, bool ownPage})? _makerOf(String maker) {
  bool any(List<String> names) => names.any(maker.contains);
  if (any(const ['xiaomi', 'redmi', 'poco'])) return (line: S.helpXiaomi, ownPage: true);
  if (any(const ['realme', 'oppo'])) return (line: S.helpOppo, ownPage: true);
  if (any(const ['tecno', 'infinix', 'itel'])) return (line: S.helpTecno, ownPage: false);
  if (any(const ['samsung'])) return (line: S.helpSamsung, ownPage: false);
  return null;
}

class _StepRow extends StatelessWidget {
  const _StepRow(this.number, this.step);

  final String number;
  final _Step step;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, fine = step.fine;
    // The number stands in the middle of the first line, whichever is higher.
    final size = Bubble.scaled(context, 30), line = MediaQuery.textScalerOf(context).scale(Type.ui.fontSize!) * Type.ui.height!;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: math.max(0, line - size) / 2, right: bubbleColumn - 30),
            child: fine == null ? BareNumber(number, size: size, color: p.ink2) : Bubble(number, size: 30, mark: fine ? Mark.filled : Mark.empty),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: math.max(0, size - line) / 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    container: true,
                    label: [number, step.text, if (fine != null) fine ? S.btnOk : S.pracNew].join(', '),
                    child: ExcludeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(step.text, style: Type.ui.copyWith(color: fine ?? false ? p.ink2 : p.ink)),
                          if (fine ?? false) Text(S.btnOk, style: Type.metaStrong.copyWith(color: p.ink)),
                        ],
                      ),
                    ),
                  ),
                  if (!(fine ?? false) && step.onPressed != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: OutlinedButton(
                        onPressed: step.onPressed,
                        child: Text(step.button, textAlign: TextAlign.center),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
