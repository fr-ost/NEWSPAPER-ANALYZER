import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/library.dart';
import '../../data/sync.dart';

/// A page that may lie out of sight, under another one or behind another tab.
/// It isn't built again for what changes meanwhile but hears of it once, when
/// it is seen again: on a cheap phone the bubble of an answer would otherwise
/// wait for every page behind the quiz.
class Awake extends StatelessWidget {
  const Awake({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Told<Library>(child: _Told<Sync>(child: child));
}

class _Told<T extends ChangeNotifier> extends StatefulWidget {
  const _Told({required this.child, super.key});

  final Widget child;

  @override
  State<_Told<T>> createState() => _ToldState<T>();
}

class _ToldState<T extends ChangeNotifier> extends State<_Told<T>> {
  /// The app has one of each, for good.
  late final T _source;
  bool _seen = true, _news = false, _tell = false;

  @override
  void initState() {
    super.initState();
    _source = context.read<T>()..addListener(_changed);
  }

  void _changed() {
    _news = true;
    if (_seen) setState(() {});
  }

  /// Flutter stops the animations of a page as soon as nothing of it can be
  /// seen, and lets them go on before it comes to light again.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _seen = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _source.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _tell = _seen && _news;
    if (_tell) _news = false;
    return InheritedProvider<T>.value(value: _source, updateShouldNotify: (_, _) => _tell, child: widget.child);
  }
}
