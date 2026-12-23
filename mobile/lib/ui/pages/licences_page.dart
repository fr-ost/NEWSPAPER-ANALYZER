import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/strings.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/link_line.dart';
import '../widgets/loaded.dart';
import '../widgets/paper.dart';

/// The licences by the name of what they are for, in alphabetical order.
typedef _Licences = Map<String, List<LicenseEntry>>;

/// Unpacking them takes a moment, so it is done once.
_Licences? _ready;

Future<_Licences> _read() async {
  final all = <String, List<LicenseEntry>>{};
  await for (final entry in LicenseRegistry.licenses) {
    for (final name in entry.packages) {
      all.putIfAbsent(name, () => []).add(entry);
    }
  }
  final names = all.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return _ready = {for (final name in names) name: all[name]!};
}

/// Forgets them, for a test with others.
@visibleForTesting
void forgetLicences() => _ready = null;

/// The licences of the code and the fonts in the app.
class LicencesPage extends StatelessWidget {
  const LicencesPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const TopBar(title: S.setLicences),
    body: Loaded<_Licences>(
      peek: (_) => _ready,
      load: (_, _) => _read(),
      version: Loaded.once,
      missing: (_) => S.errPart,
      frame: (_, body) => body,
      builder: (context, all) {
        final p = context.palette;
        final names = all.keys.toList();
        return ListView.builder(
          restorationId: 'licences',
          padding: EdgeInsets.only(bottom: pageEnd(context)),
          itemCount: names.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 12),
                child: Text(S.licNote, style: Type.excerpt.copyWith(color: p.ink2)),
              );
            }
            final name = names[i - 1], count = all[name]!.length;
            return ListRow(
              breakable(context, name),
              note: count == 1 ? '' : S.licCount(count),
              trailing: Icon(Icons.arrow_forward, size: 20, color: p.green),
              onTap: () => Go.of(context).licence(name),
            );
          },
        );
      },
    ),
  );
}

/// The licences of one [package], in full.
class LicencePage extends StatelessWidget {
  const LicencePage({required this.package, super.key});

  final String package;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const TopBar(),
    body: Loaded<List<LicenseEntry>>(
      peek: (_) => _ready?[package],
      load: (_, _) async => (await _read())[package],
      version: Loaded.once,
      missing: (_) => S.errPart,
      frame: (_, body) => body,
      builder: (context, licences) {
        final p = context.palette;
        // Some have hundreds of licences: a list of paragraphs, with a null
        // where a licence begins.
        final lines = [
          for (final licence in licences) ...[null, ...licence.paragraphs],
        ];
        // English, also for TalkBack's voice.
        return Semantics(
          container: true,
          localeForSubtree: const Locale('en'),
          child: ListView.builder(
            restorationId: 'licence',
            padding: EdgeInsets.fromLTRB(gutter, 18, gutter, pageEnd(context)),
            itemCount: lines.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Semantics(
                  header: true,
                  child: Text(breakable(context, package), style: Type.title.copyWith(color: p.ink)),
                );
              }
              final line = lines[i - 1];
              if (line == null) {
                return Container(
                  height: 1,
                  margin: EdgeInsets.only(top: i == 1 ? 12 : 24, bottom: 16),
                  color: p.rule,
                );
              }
              final centred = line.indent == LicenseParagraph.centeredIndent;
              return Padding(
                padding: EdgeInsets.only(left: centred ? 0 : 16.0 * line.indent, bottom: 10),
                child: Text(
                  line.text,
                  textAlign: centred ? TextAlign.center : TextAlign.start,
                  style: (centred ? Type.bodyStrong : Type.excerpt).copyWith(color: p.ink),
                ),
              );
            },
          ),
        );
      },
    ),
  );
}
