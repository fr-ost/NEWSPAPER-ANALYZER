import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../boot.dart';
import '../../core/bn.dart';
import '../../core/links.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/settings.dart';
import '../../data/sync.dart';
import '../../domain/day_note.dart';
import '../../services/notices.dart';
import '../../services/outside.dart';
import '../theme.dart';
import '../widgets/day_turn.dart';
import '../widgets/edition_body.dart';
import '../widgets/masthead.dart';
import '../widgets/paper.dart';
import '../widgets/story.dart';

/// The front page: the newest edition, and what is there to do with it.
class TodayPage extends StatefulWidget {
  const TodayPage({super.key});

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> with DayTurn {
  final _refresh = GlobalKey<RefreshIndicatorState>();
  Timer? _closing;

  /// The edition the page shows, whether the reader has moved the page since
  /// they came to the app, and whether it was in sight when it last heard of
  /// anything.
  String? _shown;
  bool _moved = false, _seen = true;

  /// On the date, right above the lines.
  final _day = GlobalKey();

  /// The phone lets the morning's notification through, as far as is known.
  bool _allowed = true;
  bool _asking = false;

  /// The feed's last answer when the reader came back to the app: it says
  /// nothing about now. The rounds the app makes by itself while it is open
  /// don't show, or the day's note would keep changing.
  SyncReport? _outdated;

  @override
  void initState() {
    super.initState();
    unawaited(_askPhone());
  }

  @override
  void dispose() {
    _closing?.cancel();
    super.dispose();
  }

  @override
  void cameBack() {
    _outdated = context.read<Sync>().report;
    _moved = false;
    unawaited(_askPhone());
  }

  /// A new edition is read from its top, wherever the one before was left. But
  /// nothing moves under the eyes of who is reading.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final seen = TickerMode.valuesOf(context).enabled, reading = _moved && seen && _seen;
    _seen = seen;
    final latest = context.watch<Library>().latest?.key;
    if (latest == _shown) return;
    if (_shown != null && !reading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final scroll = mounted ? PrimaryScrollController.of(context) : null;
        if (scroll == null || !scroll.hasClients) return;
        // Under another page since the app was started again it has no size yet.
        scroll.position.hasContentDimensions ? scroll.jumpTo(0) : scroll.position.correctPixels(0);
      });
    }
    _shown = latest;
  }

  Future<void> _askPhone() async {
    final allowed = await context.read<Notices>().allowed();
    if (mounted && allowed != _allowed) setState(() => _allowed = allowed);
  }

  Future<void> _allow() async {
    // The phone's question takes a moment to come. A second tap would open its
    // settings over it.
    if (_asking) return;
    _asking = true;
    try {
      await context.read<Notices>().allow();
    } finally {
      _asking = false;
    }
    if (mounted) await _askPhone();
  }

  /// Closes a line for good. The next one moves up under the finger, and the
  /// second half of a double tap must not close that too.
  void _close(VoidCallback close) {
    if (_closing?.isActive ?? false) return;
    _closing = Timer(const Duration(milliseconds: 500), () {});
    close();
    takeAlong(_day);
  }

  /// Asks the feed because the reader wants it, and says why nothing came.
  Future<void> _pull() async {
    final library = context.read<Library>(), sync = context.read<Sync>();
    String said;
    try {
      final report = await sync.run(pulled: true);
      final date = library.latest?.date;
      // Older editions may have come too, but they are not seen here.
      final day = date == null ? '' : isoDay(date);
      if (report.needsUpdate || [...report.fresh, ...report.changed].any((key) => key.startsWith(day))) return;
      final awaited = date == null || date.isBefore(newestDue(library.now));
      said = report.clockWrong
          ? S.errClock
          : report.unreachable
          ? S.errNetwork
          // An address that is behind can't know that the day's edition isn't
          // out yet; that there is none after it needs no telling.
          : report.current && (report.sure || !awaited)
          ? S.todayNothingNew
          : S.errServer;
    } on Exception {
      // What came couldn't be kept.
      said = S.errSpace;
    }
    if (mounted) say(context, said);
  }

  /// The same from a button. Nothing moves meanwhile, so a second tap does
  /// no harm.
  void _retry() => unawaited(_refresh.currentState?.show());

  /// How things stand, the weightiest first and never more than two.
  List<Widget> _lines(BuildContext context) {
    final Boot(:build, :fromPlay) = context.read<Boot>();
    final library = context.watch<Library>(), sync = context.watch<Sync>(), settings = context.watch<Settings>();
    final info = sync.info, latest = library.latest, now = library.now;
    final note = dayNote(now: now, latest: latest?.date, report: sync.report, running: sync.running && identical(sync.report, _outdated), full: sync.full, last: sync.last, abroad: isAbroad(now));
    final tooOld = info.minCode > build, notice = info.notice;
    // Google Play lets an app it has installed be renewed from there only, and
    // may have a new version later than the other places.
    final newer = info.latestCode > build && (!fromPlay || info.updateUrl == playPage);
    Widget update(String text) => switch (fromPlay ? playPage : info.updateUrl) {
      null => StatusBand(text),
      final page => StatusBand(text, action: S.btnUpdate, onAction: () => unawaited(openLink(context, page, ownApp: true))),
    };
    return [
      // This one says that no edition comes any more, so the day's note has
      // nothing to add.
      if (tooOld)
        update(S.updMust)
      else if (note != null && note.update)
        update(note.text)
      else if (note != null)
        // Without an edition the button stands in the middle of the page.
        StatusBand(_joined(note.text), action: note.retry && latest != null ? S.btnRetry : null, onAction: _retry),
      if (notice != null && notice.id != settings.closedNotice && !notice.overOn(library.date))
        _ClosingBand(
          notice.body,
          title: notice.title,
          action: notice.url == null ? null : S.btnMore,
          onAction: () => unawaited(openLink(context, notice.url!, ownApp: !isOwnHost(notice.url!.host))),
          onClose: () => _close(() => settings.closedNotice = notice.id),
        ),
      if (newer && !tooOld && !(note?.update ?? false)) update(S.updTitle),
      // Who has just said "not now" on the first page isn't asked again at once.
      if (settings.dailyNotice && !_allowed && !settings.noticeHintClosed && settings.welcomedOn != isoDay(library.date))
        _ClosingBand(S.todayNoticesOff, action: S.btnTurnOn, onAction: () => unawaited(_allow()), onClose: () => _close(() => settings.noticeHintClosed = true)),
      if (latest != null)
        if (shortNote(latest) case final text?) StatusBand(text),
    ].take(2).toList();
  }

  /// [text] with its numbers on the same line as what they count.
  static String _joined(String text) => text.replaceAllMapped(RegExp('([০-৯]) '), (m) => '${m[1]}\u00A0');

  @override
  Widget build(BuildContext context) {
    final latest = context.watch<Library>().latest;
    final lines = _lines(context);
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        key: _refresh,
        onRefresh: _pull,
        elevation: 0,
        backgroundColor: context.palette.tint,
        child: NotificationListener<UserScrollNotification>(
          onNotification: (_) {
            _moved = true;
            return false;
          },
          child: CustomScrollView(
            primary: true,
            // A place kept belongs to one edition.
            restorationId: 'today ${latest?.key}',
            slivers: [
              const SliverToBoxAdapter(child: Masthead()),
              if (latest != null)
                EditionBody(latest, lines: lines, day: _day)
              else
                SliverList.list(
                  children: [
                    if (lines.isNotEmpty) const Padding(padding: EdgeInsets.only(top: 12), child: Divider()),
                    ...lines,
                    EmptyNote(title: S.todayEmpty, action: S.btnRetry, onAction: _retry),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A [StatusBand] that the reader can close for good.
class _ClosingBand extends StatelessWidget {
  const _ClosingBand(this.text, {required this.onClose, this.title = '', this.action, this.onAction});

  final String title;
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final button = action == null
        ? null
        : TextButton(
            onPressed: onAction,
            child: Text(action!, style: Type.metaStrong),
          );
    final below = title.isNotEmpty || largeText(context);
    // A title stands level with the cross.
    final space = title.isEmpty ? 8.0 : 14.0;
    return Container(
      decoration: BoxDecoration(
        color: p.tint,
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // The cross itself ends at the margin, not the box around it.
            padding: const EdgeInsets.only(left: gutter, right: 2),
            child: Row(
              crossAxisAlignment: title.isEmpty ? CrossAxisAlignment.center : CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(top: space, bottom: below && button != null ? 0 : space),
                    child: MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (title.isNotEmpty) Text(title, style: Type.metaStrong.copyWith(color: p.ink)),
                          if (text.isNotEmpty) Text(text, style: Type.meta.copyWith(color: p.ink2)),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!below) ?button,
                IconButton(
                  onPressed: onClose,
                  icon: Icon(Icons.close, size: 20, color: p.ink2),
                  tooltip: S.btnClose,
                ),
              ],
            ),
          ),
          if (below && button != null)
            Padding(
              padding: const EdgeInsets.only(left: gutter - 12),
              child: button,
            ),
        ],
      ),
    );
  }
}
