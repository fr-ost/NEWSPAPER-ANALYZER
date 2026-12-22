/// A story the search found, and the place in its text that has the words.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/figures.dart' show Span;
import '../../core/search_text.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../theme.dart';
import 'headline.dart';
import 'marker_text.dart';
import 'paper.dart';

/// Some text from the place in [texts] where the most of [words] stand close
/// together, at least one of the [missing] among them. It begins at a word,
/// about [lead] letters earlier. Null when none of the missing is there.
String? pieceOf(Iterable<String> texts, {required List<String> missing, required List<String> words, int lead = 14}) {
  var text = '';
  var from = 0, most = 0;
  search:
  for (final t in texts) {
    for (final hit in SearchText(t).find(missing)) {
      final near = SearchText(t.substring(math.max(0, hit.start - lead), math.min(t.length, math.max(hit.end, hit.start + 30))));
      final n = words.where((w) => near.find([w]).isNotEmpty).length;
      if (n > most) (text, from, most) = (t, hit.start, n);
      if (most == words.length) break search;
    }
  }
  if (most == 0) return null;
  text = text.replaceAll('\n', ' ');
  var start = 0;
  if (from > lead) {
    final space = text.indexOf(' ', from - lead);
    start = (space < 0 || space > from ? text.lastIndexOf(' ', from) : space) + 1;
  }
  // Far more than a line holds. By characters, so that none is cut in two.
  return '${start == 0 ? '' : '…'}${text.substring(start).characters.take(200)}';
}

/// Where [words] stand in [text], in whole letters: when a word goes on, as
/// রিজার্ভ does in রিজার্ভের, half of the letter it ends with can't be marked.
List<Span> marksIn(String text, List<String> words) => [
  for (final s in SearchText(text).find(words))
    if (CharacterRange.at(text, s.start, s.end) case final r) (start: r.stringBeforeLength, end: text.length - r.stringAfterLength),
];

/// A row of what the search found: the day and the subject, and the headline
/// in full, with the words marked. One more line shows where in the text the
/// words are that the headline lacks.
class SearchHit extends StatefulWidget {
  const SearchHit(this.hit, {required this.words, required this.subject, required this.onTap, super.key});

  final Hit hit;

  /// What was searched for (see searchWords).
  final List<String> words;

  /// The id of the subject to name.
  final String subject;
  final VoidCallback onTap;

  @override
  State<SearchHit> createState() => _SearchHitState();
}

class _SearchHitState extends State<SearchHit> {
  List<Span> _marks = const [];

  /// Null when the headline has all the words.
  Future<String?>? _piece;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _look();
  }

  @override
  void didUpdateWidget(SearchHit old) {
    super.didUpdateWidget(old);
    if (old.hit != widget.hit || old.words != widget.words) _look();
  }

  void _look() {
    final library = context.read<Library>(), hit = widget.hit, words = widget.words;
    final headline = SearchText(hit.headline);
    final missing = [
      for (final w in words)
        if (headline.find([w]).isEmpty) w,
    ];
    // With large text a line holds little more than the word itself.
    final lead = largeText(context) ? 0 : 14;
    String? find(Edition? e) => pieceOf(e?.story(hit.story)?.texts ?? const [], missing: missing, words: words, lead: lead);
    _marks = marksIn(hit.headline, words);
    final open = missing.isEmpty ? null : library.peek(hit.edition);
    _piece = missing.isEmpty
        ? null
        : open != null
        ? SynchronousFuture(find(open))
        : library.edition(hit.edition).then(find);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, hit = widget.hit;
    final (read, year) = context.select((Library l) => (l.isRead(hit.edition, hit.story), l.today.year));
    final date = parseDay(hit.edition.substring(0, 10))!;
    final subject = subjects.where((s) => s.id == widget.subject).firstOrNull ?? Subject.other;
    final head = Type.headlineSmall.copyWith(color: read ? p.ink2 : p.ink), line = Type.excerpt.copyWith(color: p.ink2);
    return Semantics(
      container: true,
      button: true,
      child: Pressable(
        onTap: widget.onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.rule)),
          ),
          padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${date.year == year ? bnDayMonth(date) : bnDate(date)} · ${subject.name}',
                semanticsLabel: '${read ? '${S.a11yWasRead}, ' : ''}${bnDate(date)}, ${subject.name}',
                style: Type.meta.copyWith(color: p.ink3),
              ),
              const SizedBox(height: 2),
              if (_marks.isEmpty) Headline(hit.headline, style: head) else MarkerText(hit.headline, style: head, spans: _marks),
              if (_piece != null)
                FutureBuilder(
                  future: _piece,
                  builder: (context, found) {
                    final text = found.data;
                    if (text == null && found.connectionState == ConnectionState.done) return const SizedBox.shrink();
                    // An empty line until the text is there, so that nothing
                    // moves when it comes.
                    return Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: MarkerText(text ?? '', style: line, spans: text == null ? const [] : marksIn(text, widget.words), maxLines: 1),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
