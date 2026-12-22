/// The pieces that carry a story from page to page: its row, its facts, its
/// links, and the mark that keeps it.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/figures.dart';
import '../../core/links.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../../services/outside.dart';
import '../theme.dart';
import 'bubble.dart';
import 'headline.dart';
import 'marker_text.dart';
import 'paper.dart';

/// What a story is about, and for which exam if not for both.
String subjectLine(Story s, {bool all = false}) => [
  for (final x in all ? s.subjects : [s.subject]) x.name,
  ?S.onlyFor(s.focus),
].join(' · ');

/// A story in an edition's list: a bubble that is filled once it is read, the
/// subject, and the headline in full.
class StoryRow extends StatelessWidget {
  const StoryRow({required this.story, required this.number, required this.read, required this.onTap, this.rule = true, super.key});

  final Story story;

  /// Its place in the edition, from 1.
  final int number;
  final bool read;
  final VoidCallback onTap;
  final bool rule;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      child: BubbleRow(
        bubble: Bubble(bnDigits(number), mark: read ? Mark.filled : Mark.empty, semanticLabel: read ? S.a11yRead(number) : S.a11yUnread(number)),
        onTap: onTap,
        rule: rule,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(subjectLine(story), style: Type.meta.copyWith(color: p.ink3)),
            const SizedBox(height: 2),
            Headline(story.headline, style: Type.headline.copyWith(color: read ? p.ink2 : p.ink)),
          ],
        ),
      ),
    );
  }
}

/// Facts one under the other, parted by hairlines.
class FactList extends StatelessWidget {
  const FactList(this.facts, {this.marked = true, super.key});

  final List<String> facts;

  /// With the highlighter on the figures: for what is to be remembered.
  final bool marked;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, f) in facts.indexed)
          Container(
            decoration: BoxDecoration(
              border: i == 0 ? null : Border(top: BorderSide(color: p.rule)),
            ),
            padding: EdgeInsets.only(top: i == 0 ? 2 : 9, bottom: 9),
            child: MarkerText(f, spans: marked ? null : const <Span>[]),
          ),
      ],
    );
  }
}

/// A link out of the app: whose page it is and where.
class LinkRow extends StatelessWidget {
  const LinkRow(this.link, {this.note = '', this.rule = true, super.key});

  final SourceLink link;

  /// Before the address, such as the day of the report.
  final String note;
  final bool rule;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final host = link.uri.host.replaceFirst('www.', ''), name = publisherOf(link.uri, link.name);
    return Semantics(
      link: true,
      container: true,
      child: Pressable(
        onTap: () => unawaited(openLink(context, link.uri)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            border: rule ? Border(bottom: BorderSide(color: p.rule)) : null,
          ),
          padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(name, style: Type.button.copyWith(color: p.green)),
                    if (host != name || note.isNotEmpty)
                      Text(
                        [if (note.isNotEmpty) note, if (host != name) host].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Type.meta.copyWith(color: p.ink3),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(Icons.open_in_new, size: 18, color: p.green),
            ],
          ),
        ),
      ),
    );
  }
}

/// Leads from a question or a revision to the story it is about.
class ToStory extends StatelessWidget {
  const ToStory(this.onTap, {super.key});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      child: Pressable(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(S.quizOpenStory, style: Type.button.copyWith(color: p.green)),
              ),
              Icon(Icons.arrow_forward, size: 20, color: p.green),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps a story or a question on the reader's own page, or lets it go.
class SaveButton extends StatelessWidget {
  SaveButton.story(this.edition, Story story, {this.onDone, super.key}) : kind = Saved.story, id = story.id, body = story.raw;
  SaveButton.question(this.edition, Mcq question, {this.onDone, super.key}) : kind = Saved.question, id = question.id, body = question.raw;

  final String kind;
  final String id;
  final String edition;
  final Json body;

  /// Told after each press, for the page where the button goes away with what
  /// it let go.
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final kept = context.select((Library l) => l.isSaved(kind, id));
    return IconButton(
      onPressed: () => unawaited(toggleSaved(context, kind: kind, id: id, edition: edition, body: body).then((_) => onDone?.call())),
      icon: Icon(kept ? Icons.bookmark : Icons.bookmark_border),
      tooltip: kept ? S.btnUnsave : S.btnSave,
      isSelected: kept,
    );
  }
}

/// The same from anywhere, with a line that says what happened and, when
/// something was let go, a way to take that back.
Future<void> toggleSaved(BuildContext context, {required String kind, required String id, required String edition, required Json body}) async {
  final library = context.read<Library>(), messenger = ScaffoldMessenger.of(context);
  // Who listens to the page needs longer to reach the button: for them the
  // line stays until it is used or another one comes.
  final listening = MediaQuery.accessibleNavigationOf(context);
  final at = library.saved.where((s) => s.kind == kind && s.id == id).firstOrNull?.at;
  void line(SnackBar bar) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(bar);
  Future<bool?> toggle() async {
    try {
      return await library.toggleSaved(kind: kind, id: id, edition: edition, body: body, at: at);
    } on Exception {
      line(const SnackBar(content: Text(S.errSpaceSave)));
      return null;
    }
  }

  final kept = await toggle();
  if (kept == null) return;
  line(
    SnackBar(
      content: Text(kept ? S.toastSaved : S.toastUnsaved),
      duration: Duration(seconds: kept ? 2 : 5),
      persist: !kept && listening,
      action: kept
          ? null
          : SnackBarAction(
              label: S.btnUndo,
              onPressed: () {
                if (!library.isSaved(kind, id)) unawaited(toggle());
              },
            ),
    ),
  );
}

/// Waits for a [share] that was begun, and says so if it didn't work.
Future<void> sharing(BuildContext context, Future<void> share) async {
  try {
    await share;
  } on Exception {
    if (context.mounted) say(context, S.errShare);
  }
}

/// A line at the foot of the page that goes by itself.
void say(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
