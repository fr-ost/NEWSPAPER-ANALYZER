import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show RenderSliver;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/search_text.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../../data/sync.dart';
import '../../domain/quiz.dart';
import '../routes.dart';
import '../shell.dart';
import '../theme.dart';
import '../widgets/choice.dart';
import '../widgets/headline.dart';
import '../widgets/paper.dart';
import '../widgets/search_hit.dart';
import '../widgets/story.dart' show say;

/// All editions by month, and the search through those on the phone: words or
/// a subject turn the list of editions into one of stories.
class ArchivePage extends StatefulWidget {
  const ArchivePage({super.key});

  @override
  State<ArchivePage> createState() => _ArchivePageState();
}

/// The answer to a search.
class _Found {
  _Found(this.words, this.subject, this.hits, {this.more = false, this.failed = false});

  final List<String> words;
  final String subject;
  final List<Hit> hits;

  /// The phone has more than these.
  final bool more;
  final bool failed;

  /// The next ones have been asked for.
  bool asked = false;
}

class _ArchivePageState extends State<ArchivePage> with RestorationMixin {
  /// So many stories are read at a time.
  static const _step = 60;

  final _text = RestorableTextEditingController();

  /// The id of the subject chosen, or empty for all.
  final _subject = RestorableString('');

  /// How many stories the reader has got to, and how far down the editions
  /// they were when the search began.
  final _count = RestorableInt(_step);
  final _place = RestorableDouble(0);

  final _focus = FocusNode();
  final _subjectsRow = ScrollController();
  final _head = GlobalKey(), _field = GlobalKey();
  late final ShellState? _shell;

  /// Stands in place of the editions while there are words or a subject.
  _Found? _found;

  /// The app was ended during a search and opened again: until the answer is
  /// back there is nothing to scroll to the old place in.
  bool _returning = false;
  Timer? _soon;
  int _turn = 0;
  int? _revision;

  @override
  String get restorationId => 'archive';

  @override
  void initState() {
    super.initState();
    _shell = Shell.of(context);
    _shell?.leaves[ShellTab.archive] = _goBack;
    _focus.addListener(_makeRoom);
  }

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_text, 'words');
    registerForRestoration(_subject, 'subject');
    registerForRestoration(_count, 'count');
    registerForRestoration(_place, 'place');
    _found = null;
    _returning = _searching;
    if (_returning) unawaited(_search());
  }

  @override
  void dispose() {
    _shell?.leaves.remove(ShellTab.archive);
    _soon?.cancel();
    _text.dispose();
    _subject.dispose();
    _count.dispose();
    _place.dispose();
    _focus.dispose();
    _subjectsRow.dispose();
    super.dispose();
  }

  List<String> get _words => searchWords(_text.value.text);
  bool get _searching => _subject.value.isNotEmpty || _words.isNotEmpty;

  /// How far the page scrolls until the field is at the top.
  double get _top => _head.currentContext?.findAncestorRenderObjectOfType<RenderSliver>()?.constraints.precedingScrollExtent ?? 0;

  /// The keyboard takes half of the phone. So the title goes out of sight, or
  /// little would be seen of what is found.
  void _makeRoom() {
    if (!_focus.hasFocus) return;
    final scroll = PrimaryScrollController.of(context);
    if (scroll.offset >= _top) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(_top);
    } else {
      unawaited(scroll.animateTo(_top, duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic));
    }
  }

  /// The words or the subject are others now. While the reader is [typing]
  /// the search waits for a pause.
  void _changed({bool typing = false}) {
    _soon?.cancel();
    setState(() {});
    if (!_searching) {
      _leave();
    } else if (typing) {
      _soon = Timer(const Duration(milliseconds: 250), _search);
    } else {
      unawaited(_search());
    }
  }

  /// Asks for what the words and the subject are now. What was asked before
  /// and is answered later no longer counts.
  Future<void> _search() async {
    _soon?.cancel();
    final turn = ++_turn, words = _words, subject = _subject.value, shown = _found;
    // The same again, because an edition has come: the reader stays where
    // they are.
    final again = _returning || (shown != null && shown.subject == subject && listEquals(shown.words, words));
    final found = await _ask(words, subject, again ? _count.value : _step);
    if (!mounted || turn != _turn) return;
    final scroll = PrimaryScrollController.of(context);
    if (!_returning && shown == null) _place.value = scroll.offset;
    _count.value = math.max(_step, found.hits.length);
    setState(() {
      _found = found;
      _returning = false;
    });
    // The first story, without moving the field.
    if (!again && scroll.offset > _top) scroll.jumpTo(_top);
  }

  /// The next stories, once the reader nears the end of [found].
  Future<void> _more(_Found found) async {
    if (found.asked || found.failed) return;
    found.asked = true;
    final turn = _turn, next = await _ask(found.words, found.subject, _step, after: found.hits);
    if (!mounted || turn != _turn) return;
    _count.value = next.hits.length;
    setState(() => _found = next);
  }

  Future<_Found> _ask(List<String> words, String subject, int limit, {List<Hit> after = const []}) async {
    try {
      // One more than is shown tells whether there are more.
      final hits = await context.read<Library>().search(words, subject: subject.isEmpty ? null : subject, limit: limit + 1, offset: after.length);
      return _Found(words, subject, [...after, ...hits.take(limit)], more: hits.length > limit);
    } on Object catch (e, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: stack, context: ErrorDescription('while searching the archive')));
      return _Found(words, subject, after, more: after.isNotEmpty, failed: true);
    }
  }

  /// Back to the editions and to the place in them, without moving the field.
  void _leave() {
    _soon?.cancel();
    _turn++;
    final searched = _found != null;
    setState(() {
      _found = null;
      _returning = false;
    });
    final scroll = PrimaryScrollController.of(context);
    if (searched) scroll.jumpTo(math.max(_place.value, math.min(scroll.offset, _top)));
  }

  /// Leaves the search, if there is one.
  bool _goBack() {
    if (_text.value.text.isEmpty && _subject.value.isEmpty) return false;
    _focus.unfocus();
    _text.value.clear();
    _allSubjects();
    return true;
  }

  void _allSubjects() {
    _subject.value = '';
    _changed();
    _showSubject();
  }

  /// The row comes to a subject that is tapped by itself, but not to one
  /// chosen in another way.
  void _showSubject() {
    if (!_subjectsRow.hasClients || !_subjectsRow.position.hasContentDimensions) return;
    final i = subjects.indexWhere((s) => s.id == _subject.value) + 1;
    _subjectsRow.jumpTo(_subjectsRow.position.maxScrollExtent * i / subjects.length);
  }

  /// Gets the first editions, or says why none came.
  Future<void> _fetch() async {
    String said;
    try {
      final report = await context.read<Sync>().run(pulled: true);
      if (report.stored) return;
      said = report.clockWrong
          ? S.errClock
          : report.unreachable
          ? S.errNetwork
          : S.errServer;
    } on Exception {
      // What came couldn't be kept.
      said = S.errSpace;
    }
    if (mounted) say(context, said);
  }

  @override
  Widget build(BuildContext context) {
    final (revision, editions) = context.select((Library l) => (l.revision, l.editions));
    if (_revision != null && _revision != revision && _searching) unawaited(_search());
    _revision = revision;
    if (_returning) return const SizedBox.expand();

    final p = context.palette;
    final stored = editions.where((e) => e.stored).length, found = _found;
    final head = ColoredBox(
      key: _head,
      color: p.paper,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 6, gutter, 0),
            child: _SearchField(
              key: _field,
              text: _text.value,
              focus: _focus,
              onType: () => _changed(typing: true),
              onSearch: _changed,
              onClear: () {
                _text.value.clear();
                _changed();
                takeAlong(_field);
              },
            ),
          ),
          PrimaryScrollController(
            controller: _subjectsRow,
            scrollDirection: Axis.horizontal,
            child: ChoiceRow(
              restorationId: 'archive subjects',
              options: [('', S.archAll), for (final s in subjects) (s.id, s.name)],
              selected: _subject.value,
              onSelect: (id) {
                _subject.value = id;
                _changed();
              },
            ),
          ),
          // Where the list passes under it, if no heading stays below.
          if (largeText(context))
            Container(
              height: 1,
              margin: const EdgeInsets.symmetric(horizontal: gutter),
              color: p.rule,
            ),
        ],
      ),
    );
    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        primary: true,
        restorationId: 'archive list',
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(child: PageTitle(S.tabArchive, note: stored == 0 ? '' : S.archOnPhone(stored))),
          if (editions.isEmpty)
            SliverToBoxAdapter(
              child: Selector<Sync, bool>(
                selector: (_, sync) => sync.running,
                builder: (_, busy, _) => EmptyNote(title: S.todayEmpty, body: busy ? S.todaySyncing : '', action: S.btnRetry, onAction: busy ? null : _fetch),
              ),
            )
          else ...[
            // On a phone held sideways it would take half of the page.
            _stay(head, MediaQuery.sizeOf(context).height >= 480),
            ...(found == null ? _editions(editions) : _stories(found)),
          ],
          // The title can always be scrolled away: where that place is out of
          // reach the field would jump when a short list replaces a long one.
          SliverLayoutBuilder(
            builder: (context, c) => SliverToBoxAdapter(child: SizedBox(height: math.max(pageEnd(context), c.viewportMainAxisExtent + _top - c.precedingScrollExtent))),
          ),
        ],
      ),
    );
  }

  /// Something that keeps its place at the top when the list scrolls on, if
  /// there is [room] for that.
  static Widget _stay(Widget child, bool room) => room ? PinnedHeaderSliver(child: child) : SliverToBoxAdapter(child: child);

  List<Widget> _editions(List<EditionInfo> editions) {
    final months = <List<EditionInfo>>[];
    for (final e in editions) {
      final last = months.lastOrNull?.last.date;
      if (last == null || last.month != e.date.month || last.year != e.date.year) months.add([]);
      months.last.add(e);
    }
    return [
      for (final month in months) ...[
        SliverMainAxisGroup(
          slivers: [
            _stay(PartHead(bnMonthYear(month.first.date), note: S.editions(month.length)), !largeText(context)),
            SliverList.builder(
              itemCount: month.length,
              itemBuilder: (_, i) => _EditionRow(month[i], above: i == 0 ? null : month[i - 1]),
            ),
          ],
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    ];
  }

  List<Widget> _stories(_Found found) {
    final n = found.hits.length, words = found.words.isNotEmpty;
    if (n == 0) {
      // The words may be there under another subject.
      final elsewhere = words && found.subject.isNotEmpty;
      return [
        SliverToBoxAdapter(
          child: Semantics(
            liveRegion: true,
            child: found.failed
                ? EmptyNote(title: S.errPart, action: S.btnRetry, onAction: _changed)
                : EmptyNote(
                    title: words ? S.archNone : S.archNoneInSubject,
                    // Names such as Trump are only there in Bengali.
                    body: !words
                        ? ''
                        : _text.value.text.contains(RegExp('[A-Za-z]'))
                        ? S.archNoneLatin
                        : S.archNoneHelp,
                    action: elsewhere ? S.archInAll : null,
                    onAction: elsewhere ? _allSubjects : null,
                  ),
          ),
        ),
      ];
    }
    final title = words ? (found.more ? S.archFoundMore(n) : S.archFound(n)) : (found.more ? S.archMore(n) : S.counts(n, 0));
    return [
      SliverMainAxisGroup(
        // A new list for each search: one that has been scrolled holds on to
        // the heights of its old rows, and begins too far down with new ones.
        key: ValueKey([found.subject, ...found.words].join(' ')),
        slivers: [
          _stay(Semantics(liveRegion: true, child: PartHead(title)), !largeText(context)),
          SliverList.builder(
            itemCount: n,
            itemBuilder: (context, i) {
              if (found.more && i > n - 10) unawaited(_more(found));
              final hit = found.hits[i];
              return SearchHit(
                hit,
                key: ValueKey('${hit.edition} ${hit.story}'),
                words: found.words,
                subject: found.subject.isEmpty ? hit.subject : found.subject,
                onTap: () {
                  // Else the keyboard would be back with the reader.
                  _focus.unfocus();
                  Go.of(context).story(hit.edition, hit.story);
                },
              );
            },
          ),
        ],
      ),
    ];
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.text, required this.focus, required this.onType, required this.onSearch, required this.onClear, super.key});

  final TextEditingController text;
  final FocusNode focus;
  final VoidCallback onType;
  final VoidCallback onSearch;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Lines tall enough for the vowel signs, which the field cuts off.
    final style = Type.ui.copyWith(height: 1.7);
    OutlineInputBorder outline(Color color, double width) => OutlineInputBorder(
      borderRadius: const BorderRadius.all(Radius.circular(10)),
      borderSide: BorderSide(color: color, width: width),
    );
    // A long text scrolls inside the field. That is no reason for the page to
    // put the keyboard away.
    return NotificationListener<ScrollNotification>(
      onNotification: (_) => true,
      child: Semantics(
        // The same field for TalkBack, empty or not: it would lose its place
        // with the first letter.
        container: true,
        // With something in it, the field no longer says its hint.
        label: text.text.isEmpty ? null : S.archHint,
        child: TextField(
          controller: text,
          focusNode: focus,
          style: style.copyWith(color: p.ink),
          textInputAction: TextInputAction.search,
          // With room to spare at the top as well, which would reach out of
          // the head, the page would scroll up to show the field.
          scrollPadding: const EdgeInsets.only(bottom: 20),
          inputFormatters: [LengthLimitingTextInputFormatter(100)],
          onChanged: (_) => onType(),
          onSubmitted: (_) => onSearch(),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: p.sheet,
            constraints: const BoxConstraints(minHeight: 48),
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
            hint: Text(
              largeText(context) ? S.archHintShort : S.archHint,
              semanticsLabel: S.archHint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: p.ink3),
            ),
            prefixIcon: Icon(Icons.search, size: 22, color: p.ink3),
            suffixIcon: text.text.isEmpty ? null : IconButton(onPressed: onClear, icon: const Icon(Icons.close, size: 20), tooltip: S.archClear),
            enabledBorder: outline(p.line, 1),
            focusedBorder: outline(p.green, 2),
          ),
        ),
      ),
    );
  }
}

/// One edition: its day, its first headline, and how the reader did in its
/// quiz. An extra edition stands under the one of its day.
class _EditionRow extends StatelessWidget {
  const _EditionRow(this.edition, {this.above});

  final EditionInfo edition;

  /// The row above it in the month.
  final EditionInfo? above;

  /// [text] in which a line ends after a dot only, not between ২টি and প্রশ্ন.
  static String _together(String text) => text.replaceAll(' ', '\u00A0').replaceAll('·\u00A0', '· ');

  @override
  Widget build(BuildContext context) {
    final p = context.palette, e = edition;
    final large = largeText(context), scaler = MediaQuery.textScalerOf(context);
    final grown = math.min(scaler.scale(13) / 13, 1.5), column = 52 * grown;
    final result = context.select((Library l) => l.result(quizId(QuizKind.daily, e.key)));
    final sameDay = above?.date == e.date;
    // The headline is cut after two lines, and where text is cut its box cuts
    // the vowel signs too. So it gets the whole height of its letters, which
    // is this much more at the top and at the bottom than its lines have.
    final spare = scaler.scale(Type.headlineSmall.fontSize!) * 0.21;
    final small = Type.meta.copyWith(color: p.ink3);
    final counts = [
      if (e.stories > 0) _together(S.counts(e.stories, result?.total ?? e.mcqs)),
      // In large text these two words are too long for one line.
      if (e.weekly) large ? S.todayWeekly : _together(S.todayWeekly),
    ].join('\u00A0· ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (above != null)
          Container(
            height: 1,
            margin: EdgeInsets.only(left: sameDay ? gutter + column : 0),
            color: p.rule,
          ),
        Semantics(
          container: true,
          button: true,
          label: '${bnWeekday(e.date)}, ${bnDayMonth(e.date)}',
          child: Pressable(
            onTap: () => Go.of(context).edition(e.key),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 13),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: column,
                    child: sameDay
                        ? null
                        : ExcludeSemantics(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  NumeralBox(bnDigits(e.date.day), size: 30),
                                  const SizedBox(height: 3),
                                  Text(bnWeekdayShort(e.date), style: small),
                                ],
                              ),
                            ),
                          ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (e.extra)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(S.todayExtra, style: Type.metaStrong.copyWith(color: p.ink2)),
                          )
                        else
                          SizedBox(height: 12 - spare),
                        Headline(
                          e.headlines.firstOrNull ?? S.archEdition(bnDayMonthOf(e.date)),
                          lines: large ? 3 : 2,
                          heights: const TextHeightBehavior(applyHeightToFirstAscent: false, applyHeightToLastDescent: false),
                          style: Type.headlineSmall.copyWith(color: p.ink),
                        ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: Text(counts, style: small)),
                            if (result != null)
                              Padding(
                                padding: const EdgeInsets.only(left: 12),
                                child: Text(
                                  bnDigits('${result.right}/${result.total}'),
                                  semanticsLabel: S.pracDone(result.right, result.total),
                                  style: Type.metaStrong.copyWith(color: p.ink),
                                ),
                              ),
                            if (!e.stored)
                              Padding(
                                padding: const EdgeInsets.only(left: 12),
                                child: Icon(Icons.cloud_download_outlined, size: 18 * grown, color: p.ink3, semanticLabel: S.archAway),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
