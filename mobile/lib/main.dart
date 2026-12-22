import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'boot.dart';
import 'core/bn.dart';
import 'core/strings.dart';
import 'data/library.dart';
import 'data/models.dart';
import 'domain/quiz.dart';
import 'services/device.dart';
import 'services/licences.dart';
import 'services/notices.dart';
import 'services/reminders.dart';
import 'ui/routes.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/widgets/paper.dart';

void main() {
  // The launch screen stays until the first page has something to show.
  WidgetsFlutterBinding.ensureInitialized().deferFirstFrame();
  if (kReleaseMode) ErrorWidget.builder = (_) => const _BrokenPart();
  addLicences();
  runApp(const Start());
}

/// Gets everything ready behind the launch screen and then shows the app, or
/// a way to try again.
class Start extends StatefulWidget {
  const Start({this.open = Boot.open, super.key});

  final Future<Boot> Function({bool afresh}) open;

  @override
  State<Start> createState() => _StartState();
}

class _StartState extends State<Start> {
  final _navigator = GlobalKey<NavigatorState>();
  final _shell = GlobalKey<ShellState>();
  late final AppLifecycleListener _life;
  Boot? _boot;
  Reminders? _reminders;
  bool _failed = false;
  bool _held = true;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onResume: () {
        final boot = _boot;
        if (boot == null) return;
        unawaited(boot.sync.resume());
        unawaited(_reminders?.resume());
      },
      onPause: () => _boot?.sync.pause(),
    );
    unawaited(_open());
  }

  /// The reader's second attempt gives up the editions on the phone if it has
  /// to: they can be fetched again, and what they hold may be what stops the
  /// app.
  Future<Boot> _again() async {
    try {
      return await widget.open();
    } on Object {
      return widget.open(afresh: true);
    }
  }

  Future<void> _open({bool again = false}) async {
    try {
      final boot = await (again ? _again() : widget.open());
      if (!mounted) return;
      final reminders = Reminders(settings: boot.settings, library: boot.library, notices: Notices(boot.settings));
      setState(() {
        _boot = boot;
        _reminders = reminders;
      });
      Device.whenOnline(boot.sync.online);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(boot.sync.resume());
        unawaited(reminders.start(_tapped));
        // Settings may have come with the backup of another phone.
        unawaited(Device.launchIn(boot.settings.themeMode.name));
      });
    } on Object catch (e, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: stack, context: ErrorDescription('while the app was starting')));
      if (mounted) setState(() => _failed = true);
    } finally {
      if (_held) WidgetsBinding.instance.allowFirstFrame();
      _held = false;
    }
  }

  /// Where a tap on a notice leads.
  void _tapped(Tap tap) {
    final nav = _navigator.currentState, boot = _boot;
    if (nav == null || boot == null || !boot.settings.welcomed) return;
    Go(nav).home();
    _shell.currentState?.show(ShellTab.today, top: true);
    final latest = boot.library.latest;
    switch (tap) {
      case TodayTap():
        break;
      case EditionTap(:final key):
        // The newest one is what the first page shows, or is about to.
        if (latest != null && compareEditions(key, latest.key) < 0) Go(nav).edition(key);
      case QuizTap():
        unawaited(_toQuiz(nav, boot.library));
    }
  }

  /// The day's quiz is asked for by its name: the tap comes before the app has
  /// looked what the check in the background has stored.
  Future<void> _toQuiz(NavigatorState nav, Library library) async {
    final quiz = await library.quiz(quizId(QuizKind.daily, isoDay(library.today)));
    if (quiz != null && !library.isDone(quiz) && nav.mounted) Go(nav).quiz(quiz.id);
  }

  @override
  void dispose() {
    _life.dispose();
    _reminders?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final boot = _boot, reminders = _reminders;
    if (boot != null && reminders != null) return App(boot: boot, notices: reminders.notices, navigator: _navigator, shell: _shell);
    if (!_failed) return const SizedBox.shrink();
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: EmptyNote(
            title: S.errStart,
            action: S.btnRetry,
            onAction: () {
              setState(() => _failed = false);
              unawaited(_open(again: true));
            },
          ),
        ),
      ),
    );
  }
}

/// In the place of a part of a page that failed to draw.
class _BrokenPart extends StatelessWidget {
  const _BrokenPart();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(gutter),
    child: Text(
      S.errPart,
      textDirection: TextDirection.ltr,
      style: TextStyle(fontFamily: 'Anek', fontWeight: FontWeight.w500, fontSize: 14, height: 1.5, color: Color(0xFF7A8C85)),
    ),
  );
}
