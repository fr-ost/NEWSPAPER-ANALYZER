import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../theme.dart';
import '../widgets/edition_body.dart';
import '../widgets/loaded.dart';
import '../widgets/paper.dart';

/// An older edition, set like the front page.
class EditionPage extends StatelessWidget {
  const EditionPage({required this.edition, super.key});

  /// Its key.
  final String edition;

  /// After so many days a story's facts may have changed.
  static const _old = Duration(days: 30);

  Widget _frame(BuildContext context, Widget body) => Scaffold(
    appBar: TopBar(
      middle: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Semantics(
          header: true,
          // What TalkBack says when the page opens: which edition it is.
          namesRoute: true,
          label: '${S.appName}, ${bnDate(parseDay(edition.substring(0, 10))!)}',
          excludeSemantics: true,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(S.appName, style: Type.nameplate.copyWith(color: context.palette.green)),
          ),
        ),
      ),
    ),
    body: body,
  );

  static List<Widget> _lines(Edition e, DateTime date) => [if (date.difference(e.date) > _old) StatusBand(S.noteOld(bnDayMonthOf(e.date))), if (shortNote(e) case final text?) StatusBand(text)];

  @override
  Widget build(BuildContext context) => EditionLoaded(
    edition,
    frame: _frame,
    builder: (context, e) => _frame(
      context,
      CustomScrollView(
        restorationId: 'edition',
        slivers: [EditionBody(e, lines: _lines(e, context.read<Library>().date))],
      ),
    ),
  );
}
