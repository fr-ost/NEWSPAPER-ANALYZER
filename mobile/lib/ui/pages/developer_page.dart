import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/bn.dart';
import '../../core/links.dart';
import '../../core/strings.dart';
import '../../services/outside.dart';
import '../theme.dart';
import '../widgets/link_line.dart';
import '../widgets/paper.dart';
import '../widgets/ruled_pairs.dart';
import '../widgets/story.dart';

/// Who made the app, set like a profile in the paper. Its facts are those of
/// shahriarahmed.net, and no others.
class DeveloperPage extends StatelessWidget {
  const DeveloperPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final body = Type.body.copyWith(color: p.ink);
    final [mail, site, telegram, whatsApp, facebook, instagram, x, linkedIn, gitHub, orcid, scholar, uniqueLabs] = S.devLinks;
    return Scaffold(
      appBar: const TopBar(title: S.devTitle),
      body: ListView(
        restorationId: 'developer',
        padding: EdgeInsets.only(bottom: pageEnd(context)),
        children: [
          const _Front(),
          _inside(
            top: 16,
            bottom: 28,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(S.devWork(Developer.name, botHandle), style: body),
                const SizedBox(height: 12),
                Text(S.devScience, style: body),
              ],
            ),
          ),
          _inside(const _Extensions()),
          RuledPairs([for (final name in Developer.extensions) (name, null), (_written(Developer.uniqueLabs), Developer.uniqueLabs)]),
          const SizedBox(height: 30),
          const PartHead(S.devPaper, note: S.devCoAuthor),
          _inside(
            top: 14,
            bottom: 12,
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(Developer.paper, style: Type.headline.copyWith(color: p.ink)),
                  const SizedBox(height: 6),
                  Text('${Developer.journal} · ${bnDate(Developer.paperDate)}', style: Type.meta.copyWith(color: p.ink2)),
                ],
              ),
            ),
          ),
          _Address(orcid, _written(Developer.orcid), uri: Developer.orcid),
          _Address(scholar, Developer.scholar.host, uri: Developer.scholar),
          const SizedBox(height: 30),
          const PartHead(S.devContact, note: S.devLanguages),
          _Address(mail, Developer.email, uri: mailTo(Developer.email), ownApp: true),
          _Address(site, _written(Developer.site), uri: Developer.site),
          _Address(telegram, _written(Developer.telegram), uri: Developer.telegram, ownApp: true),
          _Address(whatsApp, Developer.whatsApp),
          _Address(facebook, _written(Developer.facebook), uri: Developer.facebook, ownApp: true),
          _Address(instagram, _written(Developer.instagram), uri: Developer.instagram, ownApp: true),
          _Address(x, _written(Developer.x), uri: Developer.x, ownApp: true),
          _Address(linkedIn, _written(Developer.linkedIn), uri: Developer.linkedIn, ownApp: true),
          _Address(gitHub, _written(Developer.gitHub), uri: Developer.gitHub, ownApp: true),
          _Address(uniqueLabs, _written(Developer.uniqueLabs), uri: Developer.uniqueLabs),
          _inside(Text(S.devCopyHint, style: Type.meta.copyWith(color: p.ink3)), top: 12),
        ],
      ),
    );
  }
}

Widget _inside(Widget child, {double top = 0, double bottom = 0}) => Padding(padding: EdgeInsets.fromLTRB(gutter, top, gutter, bottom), child: child);

/// [uri] the way it stands on a visiting card.
String _written(Uri uri) => '${uri.host}${uri.path}'.replaceFirst('www.', '').replaceFirst(RegExp(r'/$'), '');

/// The portrait on its thick rule, with the name under it, or beside it on a
/// phone held sideways.
class _Front extends StatelessWidget {
  const _Front();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rule = Container(height: 3, color: p.ink);
    final who = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(Developer.name, style: Type.title.copyWith(color: p.ink)),
        ),
        const SizedBox(height: 2),
        Text(S.devRole, style: Type.ui.copyWith(color: p.ink2)),
        Text(S.devPlace, style: Type.meta.copyWith(color: p.ink3)),
      ],
    );
    return _inside(
      top: 12,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: MediaQuery.sizeOf(context).width < 560
            ? [const _Portrait(), rule, const SizedBox(height: 14), who]
            : [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const SizedBox(width: 240, child: _Portrait()),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Padding(padding: const EdgeInsets.only(bottom: 12), child: who),
                    ),
                  ],
                ),
                rule,
              ],
      ),
    );
  }
}

/// Cut out as the papers do it: the picture's white ground becomes the page,
/// and the shoulders stand on the rule. At night the ground is a pale sheet
/// instead, or black hair would be lost in the dark.
class _Portrait extends StatelessWidget {
  const _Portrait();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final night = Theme.of(context).brightness == Brightness.dark;
    return AspectRatio(
      // Ends where the shoulders reach the picture's sides.
      aspectRatio: 640 / 520,
      child: Image.asset(
        'assets/img/developer.webp',
        semanticLabel: S.devPhoto(Developer.name),
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.6),
        color: night ? p.ink2 : p.paper,
        colorBlendMode: night ? BlendMode.multiply : BlendMode.darken,
      ),
    );
  }
}

/// The head of the list of extensions, set like the date on the front page.
class _Extensions extends StatelessWidget {
  const _Extensions();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MergeSemantics(
      child: Semantics(
        header: true,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: p.ink, width: 3),
              bottom: BorderSide(color: p.rule),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              NumeralBox(bnDigits(Developer.extensions.length)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(S.devExtensions, style: Type.heading.copyWith(color: p.ink)),
                    Text(S.devExtensionsOf, style: Type.meta.copyWith(color: p.ink2)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One line of a directory. A press opens the address, a long one copies it;
/// without a [uri] there is nothing to open and any press copies.
class _Address extends StatelessWidget {
  const _Address(this.label, this.words, {this.uri, this.ownApp = false});

  final String label;
  final String words;
  final Uri? uri;
  final bool ownApp;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final uri = this.uri;
    Future<void> copy() async {
      await copyText(uri == null || uri.isScheme('mailto') ? words : '$uri');
      if (context.mounted) say(context, S.toastCopied);
    }

    // In two columns while the longest address, 220 wide, fits beside its label.
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final columns = MediaQuery.sizeOf(context).width - 2 * gutter >= (96 + 221) * scale;
    final name = Text(label, style: Type.meta.copyWith(color: p.ink2));
    final address = Text(columns ? words : breakable(words), style: Type.button.copyWith(color: p.green));
    return Semantics(
      container: true,
      link: uri != null,
      button: uri == null,
      onTapHint: uri == null ? S.devCopy : null,
      onLongPressHint: S.devCopy,
      child: Pressable(
        onTap: () => unawaited(uri == null ? copy() : openLink(context, uri, ownApp: ownApp)),
        onLongPress: () => unawaited(copy()),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: gutter),
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.rule)),
          ),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              if (columns) SizedBox(width: 96 * scale, child: name),
              Expanded(
                child: columns ? address : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, address]),
              ),
              if (uri == null) Icon(Icons.copy, size: 18, color: p.green),
            ],
          ),
        ),
      ),
    );
  }
}
