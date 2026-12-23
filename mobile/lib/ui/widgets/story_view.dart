import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport, SelectedContent;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../boot.dart';
import '../../core/bn.dart';
import '../../core/links.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/sync.dart';
import '../../services/outside.dart';
import '../../services/share.dart';
import '../theme.dart';
import 'headline.dart';
import 'paper.dart';
import 'story.dart';

/// A story to read, in two layers: first what everyone needs, then, behind a
/// bar, what is for the written exam. What doesn't come from the report lies
/// on a tinted ground.
class StoryView extends StatelessWidget {
  const StoryView({required this.edition, required this.date, required this.story, this.copy = false, this.scroll, this.head, this.end, this.foot, super.key});

  /// The key of the edition the story is from, and its day.
  final String edition;
  final DateTime date;
  final Story story;

  /// The reader's own copy of it: the edition may say something else by now.
  final bool copy;

  final ScrollController? scroll;

  /// The headline's.
  final Key? head;

  /// Marks where the first layer ends: how far down that is tells how far the
  /// reader has come.
  final Key? end;

  /// What follows the story.
  final Widget? foot;

  // All of it is built at once, so that it can be copied in one go and
  // TalkBack finds every heading.
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    primary: false,
    controller: scroll,
    restorationId: 'story-${story.id}',
    child: _KeepLines(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Each on a layer of its own: a ripple in one doesn't draw them all.
          for (final part in [..._first(context), SizedBox(key: end), if (story.hasWritten) _Written(story), ..._last(context)]) RepaintBoundary(child: part),
        ],
      ),
    ),
  );

  List<Widget> _first(BuildContext context) {
    final p = context.palette, s = story;
    final prelims = [for (final f in s.prelimsFacts) f.text], others = [for (final f in s.otherFacts) f.text];
    final old = copy || context.read<Library>().date.difference(date).inDays > 30;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(subjectLine(s, all: true), style: Type.meta.copyWith(color: p.ink3)),
            const SizedBox(height: 4),
            Semantics(
              key: head,
              container: true,
              header: true,
              namesRoute: true,
              child: Headline(s.headline, style: titleStyle(s.headline).copyWith(color: p.ink)),
            ),
            for (final note in [if (old) S.noteOld(bnDayMonthOf(date)), if (s.excerptOnly) S.storyExcerptOnly])
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(note, style: Type.meta.copyWith(color: p.ink2)),
              ),
          ],
        ),
      ),
      if (s.whatsNew case final news?)
        _Part(
          S.secNew,
          note: S.noteAi,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Beside the other note, its date would break on a narrow phone.
              if (s.followupOf case final day?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(S.storyFollowup(bnDayMonth(day)), style: Type.meta.copyWith(color: p.ink3)),
                ),
              _Body(news),
            ],
          ),
        ),
      if (s.whatHappened.isNotEmpty) _Part(S.secWhat, note: S.noteReport, child: _Body(s.whatHappened)),
      if (prelims.isNotEmpty) _Part(S.secPrelims, note: S.noteReport, child: FactList(prelims)),
      if (s.gk.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 22),
          child: _Tinted(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 11),
              child: _Part(S.secGk, note: S.noteGk, child: FactList(s.gk, marked: false)),
            ),
          ),
        ),
      if (others.isNotEmpty) _Part(prelims.isEmpty ? S.secFactsOnly : S.secFacts, note: S.noteReport, child: FactList(others, marked: false)),
    ];
  }

  List<Widget> _last(BuildContext context) {
    final p = context.palette, s = story;
    return [
      if (s.sources.isNotEmpty) _Part(S.secSources, note: s.published == null ? S.storyUndated : S.storyPublished(bnDate(s.published!))),
      for (final link in s.sources) _link(context, link),
      if (s.official.isNotEmpty) const _Part(S.secOfficial, note: S.noteOfficial),
      for (final link in s.official) _link(context, link),
      Padding(
        padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
        child: Text(S.noteDisclaimer, style: Type.meta.copyWith(color: p.ink3)),
      ),
      SelectionContainer.disabled(
        child: Padding(
          // With a margin at the right they wouldn't stand side by side on a
          // phone 360 wide.
          padding: const EdgeInsets.only(left: gutter - 12, top: 4),
          child: Wrap(
            children: [
              SlowPress(
                onPress: () => _report(context),
                child: QuietButton(S.storyReport, icon: Icons.mail_outline, onPressed: () => _report(context)),
              ),
              SlowPress(
                onPress: () => _share(context),
                child: QuietButton(S.btnShare, icon: Icons.share_outlined, onPressed: () => _share(context)),
              ),
            ],
          ),
        ),
      ),
      if (foot case final foot?) SelectionContainer.disabled(child: foot),
      SizedBox(height: pageEnd(context)),
    ];
  }

  Widget _link(BuildContext context, SourceLink link) => SlowPress(onPress: () => unawaited(openLink(context, link.uri)), child: LinkRow(link));

  void _report(BuildContext context) =>
      unawaited(openLink(context, mailTo(Developer.email, subject: S.reportSubject(edition, story.id), body: S.reportBody(story.headline, context.read<Boot>().version)), ownApp: true));

  void _share(BuildContext context) => unawaited(sharing(context, shareStory(story, date, context.read<Sync>().info)));
}

/// A part of a story: its name, where it comes from, and what it says.
class _Part extends StatelessWidget {
  const _Part(this.name, {this.note = '', this.noteColor, this.child});

  final String name;
  final String note;
  final Color? noteColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHead(name, note: note, noteColor: noteColor),
        ?child,
      ],
    ),
  );
}

class _Body extends StatelessWidget {
  const _Body(this.text, {this.style = Type.body});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Text(setText(context, text), style: style.copyWith(color: context.palette.ink));
}

/// The ground under what doesn't come from the report.
class _Tinted extends StatelessWidget {
  const _Tinted({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: p.tint,
        border: Border.symmetric(horizontal: BorderSide(color: p.rule)),
      ),
      child: child,
    );
  }
}

/// The layer for the written exam and the bar that opens it. Opened once, it
/// is open on every story until the reader closes it.
class _Written extends StatelessWidget {
  const _Written(this.story);

  final Story story;

  static const _duration = Duration(milliseconds: 240);

  /// What is in it, when it isn't the usual question and points.
  String get _contents => story.likelyQuestion != null && story.writtenPoints.isNotEmpty
      ? S.secWrittenSub(story.writtenPoints.length)
      : [
          if (story.likelyQuestion != null) S.secQuestion,
          if (story.writtenPoints.isNotEmpty) S.secPoints,
          if (story.background != null) S.secBackground,
          if (story.claims.isNotEmpty) S.secClaims,
          if (story.whyItMatters != null) S.secWhy,
        ].join(' · ');

  void _turn(BuildContext context, {required bool open}) {
    context.read<Settings>().writtenOpen = open;
    if (!open) return;
    // Opened low on the screen, nothing of it would be seen.
    final bar = context.findRenderObject()!, scroll = Scrollable.of(context).position;
    final to = RenderAbstractViewport.of(bar).getOffsetToReveal(bar, 0).offset - scroll.viewportDimension * 0.3;
    if (to <= scroll.pixels) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(to);
    } else {
      unawaited(scroll.animateTo(to, duration: _duration, curve: Curves.easeOutCubic));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final open = context.select((Settings s) => s.writtenOpen);
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: _Tinted(
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: open ? 1 : 0),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : _duration,
          curve: Curves.easeOutCubic,
          child: _WrittenParts(story),
          builder: (context, t, parts) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectionContainer.disabled(
                child: Semantics(
                  container: true,
                  button: true,
                  expanded: open,
                  child: SlowPress(
                    onPress: () => _turn(context, open: !open),
                    child: Pressable(
                      onTap: () => _turn(context, open: !open),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 9),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(S.secWritten, style: Type.label.copyWith(color: p.green)),
                                  Text(_contents, style: Type.meta.copyWith(color: p.ink3)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Transform.rotate(
                              angle: t * math.pi,
                              child: Icon(Icons.expand_more, size: 24, color: p.green),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (t > 0)
                ClipRect(
                  child: Align(alignment: Alignment.topCenter, heightFactor: t, child: parts),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WrittenParts extends StatelessWidget {
  const _WrittenParts(this.story);

  final Story story;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, s = story;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.rule)),
      ),
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (s.likelyQuestion case final question?)
            _Part(
              S.secQuestion,
              note: S.noteQuestion,
              child: _Body(question, style: Type.bodyStrong),
            ),
          if (s.writtenPoints.isNotEmpty) _Part(S.secPoints, note: S.noteAi, child: _Points(s.writtenPoints)),
          if (s.background case final background?) _Part(S.secBackground, note: S.noteBackground, child: _Body(background)),
          if (s.claims.isNotEmpty) _Part(S.secClaims, note: S.noteClaims, noteColor: p.red, child: _Claims(s.claims)),
          if (s.whyItMatters case final why?) _Part(S.secWhy, note: S.noteAi, child: _Body(why)),
          if (s.syllabus case final syllabus?)
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
              child: Text(S.storySyllabus(syllabus), style: Type.meta.copyWith(color: p.ink3)),
            ),
        ],
      ),
    );
  }
}

/// The points of an answer, numbered.
class _Points extends StatelessWidget {
  const _Points(this.points);

  final List<String> points;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, point) in points.indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Bengali digits differ in width.
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(24),
                  child: Text(bnDigits(i + 1), style: Type.bodyStrong.copyWith(color: context.palette.ink3)),
                ),
                Expanded(child: _Body(point)),
              ],
            ),
          ),
        ),
    ],
  );
}

/// What people are quoted with. Who says several things is named once.
class _Claims extends StatelessWidget {
  const _Claims(this.claims);

  final List<Claim> claims;

  @override
  Widget build(BuildContext context) {
    // One without a name goes first: under a name it would be that person's.
    final sorted = [...claims.where((c) => c.by.isEmpty), ...claims.where((c) => c.by.isNotEmpty)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in sorted.indexed) ...[if (i > 0) const SizedBox(height: 8), if (c.by.isNotEmpty && (i == 0 || sorted[i - 1].by != c.by)) _Body(c.by, style: Type.bodyStrong), _Body(c.text)],
      ],
    );
  }
}

/// Among text that can be selected, holding a finger down selects. On [child],
/// which is there to be pressed, a slow press is a press as well.
class SlowPress extends StatelessWidget {
  const SlowPress({required this.onPress, required this.child, super.key});

  final VoidCallback onPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(onLongPress: onPress, excludeFromSemantics: true, child: child);
}

/// Text copied out of [child] keeps its lines: by itself each paragraph would
/// run on into the next. Its spaces are ordinary ones again.
class _KeepLines extends StatefulWidget {
  const _KeepLines({required this.child});

  final Widget child;

  @override
  State<_KeepLines> createState() => _KeepLinesState();
}

class _KeepLinesState extends State<_KeepLines> {
  final _lines = _Lines();

  @override
  void dispose() {
    _lines.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionContainer(delegate: _lines, child: widget.child);
}

class _Lines extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final lines = [for (final s in selectables) ?s.getSelectedContent()?.plainText];
    return lines.isEmpty ? null : SelectedContent(plainText: lines.join('\n').replaceAll('\u00A0', ' '));
  }
}
