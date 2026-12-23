import 'dart:async';

import 'package:flutter/rendering.dart' show Selectable, SelectionRegistrar;
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show FocusSemanticEvent;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart' hide Focus;
import '../../domain/quiz.dart';
import '../routes.dart';
import '../widgets/choice.dart';
import '../widgets/loaded.dart';
import '../widgets/paper.dart';
import '../widgets/story.dart';
import '../widgets/story_end.dart';
import '../widgets/story_pager.dart';
import '../widgets/story_view.dart';

/// The stories of one edition, side by side to swipe through.
class ReaderPage extends StatelessWidget {
  const ReaderPage({required this.edition, this.story, super.key});

  final String edition;
  final String? story;

  @override
  Widget build(BuildContext context) => EditionLoaded(
    edition,
    frame: (_, body) => Scaffold(appBar: const TopBar(close: true), body: body),
    builder: (_, e) => _Reader(edition: e, first: story),
  );
}

class _Reader extends StatefulWidget {
  const _Reader({required this.edition, this.first});

  final Edition edition;

  /// The id of the story to open at.
  final String? first;

  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> with RestorationMixin {
  /// The story on the screen, by its id: in a corrected edition, or in the
  /// one found after a restart, it may have another place.
  final _story = RestorableStringN(null);
  late final _pages = PageController(initialPage: _at);
  final _heads = <String, GlobalKey>{}, _ends = <String, GlobalKey>{};
  final _scrolls = <String, ScrollController>{};
  final _selection = GlobalKey<SelectionAreaState>();

  /// While a page turns by itself.
  final _turning = ValueNotifier(false);

  /// The page of each story, made once: its text isn't laid out again for what
  /// else changes in the reader.
  final _views = <String, Widget>{};

  /// The stories whose pages are built: what can be seen, and at rest those on
  /// both sides. Building one takes a cheap phone longer than a frame, and each
  /// swipe would begin with that.
  final _built = ValueNotifier(const <String>{});
  Timer? _ahead;

  late final AppLifecycleListener _app;
  bool _away = false, _covered = false;

  /// Where the screen ends, clear of the phone's own bar.
  double _foot = 0;

  /// The story the pages last stood still at, for how many seconds it has
  /// been looked at, and the time its end has been in sight.
  String? _open;
  int _seconds = 0;
  Timer? _clock, _dwell;

  List<Story> get _stories => widget.edition.stories;
  int _place(String? id) => _stories.indexWhere((s) => s.id == id);
  int get _at => _place(_story.value);

  @override
  String get restorationId => 'reader';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_story, 'story');
    if (_at < 0) _story.value = _stories[_place(widget.first) < 0 ? 0 : _place(widget.first)].id;
  }

  @override
  void initState() {
    super.initState();
    _app = AppLifecycleListener(onHide: () => _setAway(true), onShow: () => _setAway(false));
  }

  void _setAway(bool away) {
    _away = away;
    _follow();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _covered = !(ModalRoute.isCurrentOf(context) ?? true);
    _foot = MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).bottom;
    // Under the sheet with the text size only what is seen is laid out again.
    if (_covered || _built.value.isEmpty) _built.value = {_story.value!};
    _prepare();
    _follow();
  }

  @override
  void didUpdateWidget(_Reader old) {
    super.didUpdateWidget(old);
    if (old.edition == widget.edition) return;
    // A selection doesn't survive that its text is taken away.
    _selection.currentState?.selectableRegion.clearSelection();
    final was = old.edition.stories.indexWhere((s) => s.id == _story.value);
    // The story itself may be gone: then the one that has its place.
    if (_at < 0) _story.value = _stories[was.clamp(0, _stories.length - 1)].id;
    _views.clear();
    _built.value = {_story.value!};
    _prepare();
    final now = _at;
    if (!_pages.hasClients) return;
    // Under another page since the app was started again they have no size yet.
    if (!_pages.position.hasViewportDimension) return _pages.jumpToPage(now);
    // A finger may rest between two stories.
    if (now == was) return _show(_pages.page!);
    // The pages are laid out with the right story in place at once, and then
    // an animation that still heads for the old place is ended.
    _pages.position.correctPixels(now * _pages.position.viewportDimension);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pages.hasClients) _pages.jumpToPage(_at);
    });
  }

  @override
  void dispose() {
    _app.dispose();
    _clock?.cancel();
    _dwell?.cancel();
    _ahead?.cancel();
    _pages.dispose();
    for (final s in _scrolls.values) {
      s.dispose();
    }
    _built.dispose();
    _turning.dispose();
    _story.dispose();
    super.dispose();
  }

  // ---- What counts as read

  /// Follows what the reader looks at. A story is read when the end of its
  /// first layer has been in sight, or gone by, for a second, or when the
  /// reader goes on from it after ten. The clocks run only while the pages
  /// stand still and nothing lies over them, so that swiping past leaves no
  /// mark, nor does a phone that was put down.
  void _follow() {
    // A turning page may stop in the middle of a layout: nothing can be
    // measured then.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      return WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
    }
    if (!mounted || !_pages.hasClients || !_pages.position.hasContentDimensions) return;
    final page = _pages.page!, still = (page - page.round()).abs() < 0.001;
    final story = _stories[page.round().clamp(0, _stories.length - 1)];
    if (still && story.id != _open) {
      if (_place(_open) < _place(story.id)) _goOn();
      _stop();
      _open = story.id;
      _seconds = 0;
    }
    final library = context.read<Library>();
    if (!still || _away || _covered || library.isRead(widget.edition.key, story.id)) return _stop();
    _clock ??= Timer.periodic(const Duration(seconds: 1), (_) => _seconds++);
    if (!_atEnd(story)) {
      _dwell?.cancel();
      _dwell = null;
    } else {
      _dwell ??= Timer(const Duration(seconds: 1), () => _read(story.id));
    }
  }

  void _stop() {
    _clock?.cancel();
    _dwell?.cancel();
    _clock = _dwell = null;
  }

  /// Whether the end of the first layer is on the screen, with a little of
  /// what follows, or above it.
  bool _atEnd(Story story) {
    final end = _ends[story.id]?.currentContext?.findRenderObject();
    return end is RenderBox && end.hasSize && end.localToGlobal(Offset.zero).dy <= _foot - 32;
  }

  void _goOn() {
    if (_seconds >= 10 && _open != null) _read(_open!);
  }

  void _read(String id) {
    _stop();
    final story = widget.edition.story(id);
    // On a full phone it is read for now; nothing is lost that is worth a line.
    if (story != null) unawaited(context.read<Library>().markRead(widget.edition, story).catchError((Object _) {}, test: (e) => e is Exception));
  }

  // ---- What is built

  /// Builds what lies beside the story on the screen, one page at a time and
  /// only while nothing moves.
  void _prepare() {
    _ahead?.cancel();
    if (_covered) return;
    _ahead = Timer(const Duration(milliseconds: 400), () {
      if (_moving(_pages) || _moving(_scroll(_story.value!))) return _prepare();
      final at = _at;
      final near = [
        for (final i in [at, at + 1, at - 1])
          if (i >= 0 && i < _stories.length) _stories[i].id,
      ];
      final next = near.where((id) => !_built.value.contains(id)).firstOrNull;
      _built.value = {
        for (final id in near)
          if (id == next || _built.value.contains(id)) id,
      };
      if (next != null) _prepare();
    });
  }

  static bool _moving(ScrollController c) => c.hasClients && c.position.isScrollingNotifier.value;

  /// At [page] two stories may be in sight.
  void _show(double page) {
    final seen = {
      for (final i in [(page + 0.001).floor(), (page - 0.001).ceil()]) _stories[i.clamp(0, _stories.length - 1)].id,
    };
    if (!_built.value.containsAll(seen)) _built.value = {..._built.value, ...seen};
  }

  // ---- Where to

  bool _onScroll(Notification n) {
    if (n is ScrollStartNotification && n.depth == 0) _ahead?.cancel();
    if (n is ScrollEndNotification && n.depth == 0) _prepare();
    if (n is ScrollUpdateNotification && n.depth == 0) {
      _show(_pages.page!);
      // The bar speaks of the story that takes up most of the screen.
      final id = _stories[_pages.page!.round().clamp(0, _stories.length - 1)].id;
      // What was selected in the one before would stay behind it.
      if (id != _story.value) _selection.currentState?.selectableRegion.clearSelection();
      _story.value = id;
    }
    if (n is ScrollNotification || n is ScrollMetricsNotification) _follow();
    return false;
  }

  Future<void> _turnTo(String id) async {
    final to = _place(id);
    if (to < 0) return;
    if ((to - _at).abs() > 1 || MediaQuery.disableAnimationsOf(context)) return _pages.jumpToPage(to);
    // Tapped twice, the page would be stopped on its way and fall back.
    _turning.value = true;
    await _pages.animateToPage(to, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    if (mounted) _turning.value = false;
  }

  /// From the foot of a story to the head of another. TalkBack has to be taken
  /// along: the row it stands on goes away.
  Future<void> _leadTo(String id) async {
    await _turnTo(id);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && _story.value == id) _heads[id]?.currentContext?.findRenderObject()?.sendSemanticsEvent(const FocusSemanticEvent());
  }

  void _startQuiz(Quiz quiz) {
    _goOn();
    Go.of(context).quizInstead(quiz.id);
  }

  ScrollController _scroll(String story) => _scrolls.putIfAbsent(story, ScrollController.new);

  Widget _view(Story s) => _views[s.id] ??= StoryView(
    edition: widget.edition.key,
    date: widget.edition.date,
    story: s,
    scroll: _scroll(s.id),
    head: _heads.putIfAbsent(s.id, GlobalKey.new),
    end: _ends.putIfAbsent(s.id, GlobalKey.new),
    foot: StoryEnd(edition: widget.edition, story: s, onStory: (id) => unawaited(_leadTo(id)), onQuiz: _startQuiz),
  );

  /// The story's place among the pages, whether it is built or not. Only the
  /// one on the screen is there for TalkBack, the Tab key and "select all".
  Widget _leaf(Story s) => ListenableBuilder(
    // Keeps the place in each story while the reader is in another.
    key: PageStorageKey(s.id),
    listenable: Listenable.merge([_built, _story]),
    builder: (_, _) {
      if (!_built.value.contains(s.id)) return const SizedBox.expand();
      final beside = s.id != _story.value;
      return ExcludeSemantics(
        excluding: beside,
        child: ExcludeFocus(
          excluding: beside,
          child: _Selectable(!beside, child: _view(s)),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _story,
    builder: (_, page) => PageKeys(scroll: _scroll(_story.value!), text: true, child: page!),
    child: _page(context),
  );

  Widget _page(BuildContext context) => Scaffold(
    appBar: PreferredSize(
      preferredSize: const TopBar().preferredSize,
      child: ListenableBuilder(
        listenable: _story,
        builder: (context, _) => TopBar(
          close: true,
          middle: StoryPager(
            edition: widget.edition,
            at: _at,
            pages: _pages,
            onTap: () => unawaited(showStories(context, edition: widget.edition, at: _story.value!, onStory: (id) => unawaited(_turnTo(id)), onQuiz: _startQuiz)),
          ),
          actions: [
            IconButton(onPressed: () => unawaited(showTextSize(context)), icon: const Icon(Icons.format_size), tooltip: S.storyTextSize),
            SaveButton.story(widget.edition.key, _stories[_at]),
          ],
        ),
      ),
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: ValueListenableBuilder(
        valueListenable: _turning,
        builder: (_, turning, pages) => IgnorePointer(ignoring: turning, child: pages),
        child: SelectionArea(
          key: _selection,
          child: NotificationListener<Notification>(
            onNotification: _onScroll,
            child: PageView.builder(
              controller: _pages,
              // That is, it keeps the pages on both sides.
              allowImplicitScrolling: true,
              itemCount: _stories.length,
              findChildIndexCallback: (key) {
                final at = _stories.indexWhere((s) => PageStorageKey(s.id) == key);
                return at < 0 ? null : at;
              },
              itemBuilder: (_, i) => _leaf(_stories[i]),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A part of the page whose texts can be selected only while [now] says so.
/// "Select all" would otherwise take the stories beside this one too. (An area
/// for each story instead would now and then take a swipe for a selection.)
class _Selectable extends StatefulWidget {
  const _Selectable(this.now, {required this.child});

  final bool now;
  final Widget child;

  @override
  State<_Selectable> createState() => _SelectableState();
}

class _SelectableState extends State<_Selectable> implements SelectionRegistrar {
  final _texts = <Selectable>{};
  SelectionRegistrar? _area;

  void _offer(bool now) {
    final area = _area;
    if (area != null) _texts.forEach(now ? area.add : area.remove);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final area = SelectionContainer.maybeOf(context);
    if (area == _area) return;
    if (widget.now) _offer(false);
    _area = area;
    if (widget.now) _offer(true);
  }

  @override
  void didUpdateWidget(_Selectable old) {
    super.didUpdateWidget(old);
    if (old.now != widget.now) _offer(widget.now);
  }

  @override
  void add(Selectable text) {
    if (_texts.add(text) && widget.now) _area?.add(text);
  }

  @override
  void remove(Selectable text) {
    if (_texts.remove(text) && widget.now) _area?.remove(text);
  }

  @override
  Widget build(BuildContext context) => SelectionRegistrarScope(registrar: this, child: widget.child);
}
