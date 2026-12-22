import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../boot.dart';
import '../../core/bn.dart';
import '../../core/links.dart';
import '../../core/strings.dart';
import '../../data/models.dart';
import '../../data/sync.dart';
import '../../services/outside.dart';
import '../../services/share.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/link_line.dart';
import '../widgets/masthead.dart';
import '../widgets/paper.dart';
import '../widgets/ruled_pairs.dart';
import '../widgets/story.dart';

/// The paper's imprint: what the app is, how it is made, and what it is not.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  Future<void> _share(BuildContext context) async {
    try {
      await shareApp(context.read<Sync>().info);
    } on PlatformException {
      if (context.mounted) say(context, S.errShare);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, go = Go.of(context);
    Widget inside(Widget child, {double top = 0, double bottom = 0}) => Padding(padding: EdgeInsets.fromLTRB(gutter, top, gutter, bottom), child: child);
    Widget text(String words) => Text(words, style: Type.body.copyWith(color: p.ink));
    Widget row(String title, IconData icon, VoidCallback onTap, {String note = ''}) => ListRow(
      title,
      note: note,
      trailing: Icon(icon, size: 20, color: p.green),
      onTap: onTap,
    );
    return Scaffold(
      appBar: const TopBar(title: S.meAbout),
      body: ListView(
        restorationId: 'about',
        padding: EdgeInsets.only(top: 10, bottom: pageEnd(context)),
        children: [
          const Masthead(),
          inside(
            top: 14,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  container: true,
                  header: true,
                  child: Text(S.appName, style: Type.heading.copyWith(color: p.ink)),
                ),
                const SizedBox(height: 4),
                Text('${S.onb1} ${S.onb3}', style: Type.excerpt.copyWith(color: p.ink2)),
                const SizedBox(height: 6),
                Text(S.setVersion(bnDigits(context.read<Boot>().version)), style: Type.meta.copyWith(color: p.ink3)),
              ],
            ),
          ),
          inside(const SectionHead(S.aboutNotGovTitle), top: 24),
          inside(text(S.aboutNotGov)),
          inside(const SectionHead(S.aboutOfficialTitle), top: 24),
          LinkRow(SourceLink(S.aboutOfficial, commissionUrl), rule: false),
          inside(const SectionHead(S.aboutAiTitle), top: 24),
          inside(text(S.aboutAi)),
          inside(const SectionHead(S.aboutSourcesTitle), top: 24),
          inside(text(S.aboutSources), bottom: 4),
          RuledPairs(publishers),
          inside(text(S.aboutTakedown), top: 16, bottom: 4),
          LinkLine(
            mailTo(Developer.email),
            child: Text(largeText(context) ? breakable(Developer.email) : Developer.email, style: Type.button.copyWith(color: p.green)),
          ),
          inside(Container(height: 3, color: p.ink), top: 24),
          row(S.aboutContact, Icons.arrow_forward, go.contact),
          row(S.setPrivacy, Icons.arrow_forward, go.privacy),
          row(S.setLicences, Icons.arrow_forward, go.licences),
          row(S.meDeveloper, Icons.arrow_forward, go.developer, note: Developer.name),
          row(S.setChannel, Icons.open_in_new, () => unawaited(openLink(context, channelUrl, ownApp: true)), note: channelHandle),
          row(S.setBot, Icons.open_in_new, () => unawaited(openLink(context, botUrl, ownApp: true)), note: botHandle),
          row(S.setShareApp, Icons.share_outlined, () => unawaited(_share(context))),
        ],
      ),
    );
  }
}
