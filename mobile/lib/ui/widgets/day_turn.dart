import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/library.dart';
import '../../data/sync.dart';
import '../../domain/day_note.dart';

/// Draws a page again when the clock alone has changed what it says: the date
/// turns at midnight, the reader's day at eight, and what is said of the
/// morning's edition with the hour.
mixin DayTurn<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _life;
  Timer? _next;

  @override
  void initState() {
    super.initState();
    _wait();
    // A timer stands still while the phone sleeps.
    _life = AppLifecycleListener(
      onResume: () {
        setState(cameBack);
        _wait();
      },
    );
  }

  /// The reader has come back to the app; the page is drawn again after this.
  @protected
  void cameBack() {}

  void _wait() {
    _next?.cancel();
    _next = Timer(untilNextNote(context.read<Library>().now), () {
      setState(() {});
      context.read<Sync>().turned();
      _wait();
    });
  }

  @override
  void dispose() {
    _life.dispose();
    _next?.cancel();
    super.dispose();
  }
}
