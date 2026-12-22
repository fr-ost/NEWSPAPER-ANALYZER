import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../theme.dart';
import '../widgets/paper.dart';
import '../widgets/story.dart';

/// The day of the edition [key]; an extra one's says more than its date.
DateTime? editionDay(String key) => parseDay(key.split('-').take(3).join('-'));

/// A saved story from the reader's own copy, for one that is in no edition on
/// the phone. Everything is open: nothing leads on from here.
class SavedStoryPage extends StatefulWidget {
  const SavedStoryPage(this.id, {super.key});

  final String id;

  @override
  State<SavedStoryPage> createState() => _SavedStoryPageState();
}

class _SavedStoryPageState extends State<SavedStoryPage> {
  /// Kept while the page is open: the reader may let the story go here.
  late final Saved? _saved = context.read<Library>().saved.where((s) => s.kind == Saved.story && s.id == widget.id).firstOrNull;
  late final Story? _story = _saved == null ? null : Story.parse(_saved.body);

  @override
  Widget build(BuildContext context) {
    final saved = _saved, s = _story, p = context.palette;
    if (saved == null || s == null) {
      return const Scaffold(
        appBar: TopBar(title: S.meSaved),
        body: SingleChildScrollView(child: EmptyNote(title: S.toastUnsaved)),
      );
    }
    Widget text(String t) => Text(t, style: Type.body.copyWith(color: p.ink));
    Widget small(String t) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(t, style: Type.meta.copyWith(color: p.ink2)),
    );
    List<Widget> part(String title, String note, List<Widget> children, {Color? noteColor}) => [const SizedBox(height: 18), SectionHead(title, note: note, noteColor: noteColor), ...children];
    Widget report(List<Widget> children) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    // What isn't from the report stands on a ground of its own.
    Widget added(List<Widget> children) => Container(
      margin: const EdgeInsets.only(top: 22),
      padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 20),
      color: p.tint,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    final day = editionDay(saved.edition), prelims = s.prelimsFacts, others = s.otherFacts, published = s.published;
    return Scaffold(
      appBar: TopBar(title: S.meSaved, actions: [SaveButton.story(saved.edition, s)]),
      body: ListView(
        restorationId: 'saved story',
        padding: EdgeInsets.only(top: 16, bottom: pageEnd(context)),
        children: [
          report([
            Text(subjectLine(s, all: true), style: Type.meta.copyWith(color: p.ink3)),
            const SizedBox(height: 4),
            Semantics(
              header: true,
              child: Text(s.headline, style: titleStyle(s.headline).copyWith(color: p.ink)),
            ),
            if (day != null) small(S.noteOld(bnDayMonthOf(day))),
            if (s.excerptOnly) small(S.storyExcerptOnly),
            if (s.whatsNew case final t?) ...part(S.secNew, S.noteReport, [text(t)]),
            if (s.whatHappened.isNotEmpty) ...part(S.secWhat, S.noteReport, [text(s.whatHappened)]),
            if (prelims.isNotEmpty)
              ...part(S.secPrelims, S.noteReport, [
                FactList([for (final f in prelims) f.text]),
              ]),
          ]),
          if (s.gk.isNotEmpty) added(part(S.secGk, '', [FactList(s.gk, marked: false), small(S.noteGk)])),
          if (others.isNotEmpty)
            report(
              part(prelims.isEmpty ? S.secFactsOnly : S.secFacts, S.noteReport, [
                FactList([for (final f in others) f.text], marked: false),
              ]),
            ),
          if (s.hasWritten)
            added([
              if (s.likelyQuestion case final t?) ...part(S.secQuestion, S.noteQuestion, [text(t)]),
              if (s.writtenPoints.isNotEmpty) ...part(S.secPoints, S.noteAi, [FactList(s.writtenPoints, marked: false)]),
              if (s.background case final t?) ...part(S.secBackground, S.noteBackground, [text(t)]),
              if (s.claims.isNotEmpty)
                ...part(S.secClaims, S.noteClaims, noteColor: p.red, [
                  FactList(marked: false, [
                    for (final c in s.claims) [if (c.by.isNotEmpty) c.by, c.text].join(': '),
                  ]),
                ]),
              if (s.whyItMatters case final t?) ...part(S.secWhy, S.noteAi, [text(t)]),
            ]),
          if (s.sources.isNotEmpty) report(part(S.secSources, published == null ? S.storyUndated : S.storyPublished(bnDate(published)), const [])),
          for (final link in s.sources) LinkRow(link),
          report([const SizedBox(height: 8), small(S.noteDisclaimer)]),
        ],
      ),
    );
  }
}
