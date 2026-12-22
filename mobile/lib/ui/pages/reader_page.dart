import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show FocusSemanticEvent;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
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
  final _selection = GlobalKey<SelectionAreaState>();

  /// While a page turns by itself.
  final _turning = ValueNotifier(false);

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
    final now = _at;
    if (now == was || !_pages.hasClients) return;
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
    _pages.dispose();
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
    if (story != null) unawaited(context.read<Library>().markRead(widget.edition, story));
  }

  // ---- Where to

  bool _onScroll(Notification n) {
    if (n is ScrollUpdateNotification && n.depth == 0) {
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

  @override
  Widget build(BuildContext context) => Scaffold(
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
              itemCount: _stories.length,
              findChildIndexCallback: (key) {
                final at = _stories.indexWhere((s) => PageStorageKey(s.id) == key);
                return at < 0 ? null : at;
              },
              itemBuilder: (context, i) => StoryView(
                // Keeps the place in each story while the reader is in another.
                key: PageStorageKey(_stories[i].id),
                edition: widget.edition.key,
                date: widget.edition.date,
                story: _stories[i],
                head: _heads.putIfAbsent(_stories[i].id, GlobalKey.new),
                end: _ends.putIfAbsent(_stories[i].id, GlobalKey.new),
                foot: StoryEnd(edition: widget.edition, story: _stories[i], onStory: (id) => unawaited(_leadTo(id)), onQuiz: _startQuiz),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
