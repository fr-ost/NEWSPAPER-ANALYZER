/// Pages know only names (an edition's key, a quiz's id). These find what the
/// name stands for: at once if it was open lately, else on the phone, else in
/// the feed.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/sync.dart';
import '../../domain/quiz.dart';
import 'paper.dart';

/// Shows what [load] finds. Meanwhile, and when it finds nothing, there is a
/// line in the [frame], which keeps the page's way back.
class Loaded<T extends Object> extends StatefulWidget {
  const Loaded({required this.load, required this.builder, this.peek, this.renew = true, this.missing = _notHere, this.frame = barePage, super.key});

  /// What is at hand without waiting.
  final T? Function(Library library)? peek;
  final Future<T?> Function(Library library, Sync sync) load;
  final Widget Function(BuildContext context, T value) builder;

  /// Look again when an edition has come or changed. What is shown stays
  /// until there is something newer.
  final bool renew;

  /// What to say when there is nothing.
  final String Function(BuildContext context) missing;
  final Widget Function(BuildContext context, Widget body) frame;

  static String _notHere(BuildContext context) => context.read<Sync>().full ? S.errSpace : S.errNotOnPhone;

  @override
  State<Loaded<T>> createState() => _LoadedState<T>();
}

/// A page with nothing but its way back.
Widget barePage(BuildContext context, Widget body) => Scaffold(appBar: const TopBar(), body: body);

class _LoadedState<T extends Object> extends State<Loaded<T>> {
  T? _value;
  bool _failed = false;
  int? _revision;
  int _turn = 0;

  Future<void> _load() async {
    final turn = ++_turn;
    T? value;
    try {
      value = await widget.load(context.read<Library>(), context.read<Sync>());
    } on Object catch (e, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: e, stack: stack, context: ErrorDescription('while a page was loading')));
    }
    if (!mounted || turn != _turn) return;
    setState(() {
      _value = value ?? _value;
      _failed = _value == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final revision = context.select((Library l) => l.revision);
    if (_revision == null || (widget.renew && revision != _revision)) {
      _revision = revision;
      final ready = widget.peek?.call(context.read<Library>());
      if (ready != null) {
        _turn++;
        _value = ready;
        _failed = false;
      } else {
        unawaited(_load());
      }
    }
    final value = _value;
    if (value != null) return widget.builder(context, value);
    return widget.frame(
      context,
      _failed
          ? SingleChildScrollView(
              child: EmptyNote(
                title: widget.missing(context),
                action: S.btnRetry,
                onAction: () {
                  setState(() => _failed = false);
                  unawaited(_load());
                },
              ),
            )
          : const Waiting(),
    );
  }
}

/// The edition [edition], from the phone or else from the feed.
class EditionLoaded extends StatelessWidget {
  const EditionLoaded(this.edition, {required this.builder, this.frame = barePage, super.key});

  final String edition;
  final Widget Function(BuildContext context, Edition edition) builder;
  final Widget Function(BuildContext context, Widget body) frame;

  @override
  Widget build(BuildContext context) => Loaded<Edition>(
    key: ValueKey(edition),
    peek: (library) => library.peek(edition),
    load: (library, sync) async => await library.edition(edition) ?? await sync.fetch(edition),
    builder: builder,
    frame: frame,
  );
}

/// The quiz named [quiz] (see quizId). It stays as it was opened, whatever
/// comes from the feed meanwhile.
class QuizLoaded extends StatelessWidget {
  const QuizLoaded(this.quiz, {required this.builder, this.frame = barePage, super.key});

  final String quiz;
  final Widget Function(BuildContext context, Quiz quiz) builder;
  final Widget Function(BuildContext context, Widget body) frame;

  @override
  Widget build(BuildContext context) {
    final name = quizName(quiz);
    return Loaded<Quiz>(
      key: ValueKey(quiz),
      renew: false,
      load: (library, sync) async {
        if (name != null && name.$1 != QuizKind.monthly && await library.edition(name.$2) == null) await sync.fetch(name.$2);
        return library.quiz(quiz);
      },
      missing: (context) => name?.$1 == QuizKind.monthly
          ? S.monthlyQuizWait
          : name != null && context.read<Library>().peek(name.$2) != null
          ? S.quizNoneHere
          : Loaded._notHere(context),
      builder: builder,
      frame: frame,
    );
  }
}

/// A thin line that runs along the top while something is on its way. What
/// comes from the phone comes sooner than it shows.
class Waiting extends StatefulWidget {
  const Waiting({super.key});

  @override
  State<Waiting> createState() => _WaitingState();
}

class _WaitingState extends State<Waiting> {
  late final Timer _soon;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _soon = Timer(const Duration(milliseconds: 400), () => setState(() => _shown = true));
  }

  @override
  void dispose() {
    _soon.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _shown
      ? const Align(
          alignment: Alignment.topCenter,
          child: LinearProgressIndicator(minHeight: 3, semanticsLabel: S.todaySyncing),
        )
      : const SizedBox.shrink();
}
