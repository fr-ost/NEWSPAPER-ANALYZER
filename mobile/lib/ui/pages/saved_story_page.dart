import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/bn.dart';
import '../../core/strings.dart';
import '../../data/library.dart';
import '../../data/models.dart';
import '../../data/store.dart';
import '../widgets/paper.dart';
import '../widgets/story.dart';
import '../widgets/story_view.dart';

/// The day of the edition [key]; an extra one's says more than its date.
DateTime? editionDay(String key) => parseDay(key.split('-').take(3).join('-'));

/// A saved story from the reader's own copy, for one that is in no edition on
/// the phone.
class SavedStoryPage extends StatefulWidget {
  const SavedStoryPage(this.id, {super.key});

  final String id;

  @override
  State<SavedStoryPage> createState() => _SavedStoryPageState();
}

class _SavedStoryPageState extends State<SavedStoryPage> {
  /// Kept while the page is open: the reader may let the story go here.
  late final Saved? _saved = context.read<Library>().saved.where((s) => s.kind == Saved.story && s.id == widget.id).firstOrNull;
  late final Story? _story = _saved == null ? null : Story.parse(_saved.body);
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved, story = _story, day = saved == null ? null : editionDay(saved.edition);
    if (saved == null || story == null || day == null) {
      return const Scaffold(
        appBar: TopBar(title: S.meSaved),
        body: SingleChildScrollView(child: EmptyNote(title: S.toastUnsaved)),
      );
    }
    return PageKeys(
      scroll: _scroll,
      text: true,
      child: Scaffold(
        appBar: TopBar(title: S.meSaved, actions: [SaveButton.story(saved.edition, story)]),
        body: SafeArea(
          top: false,
          bottom: false,
          child: SelectionArea(
            child: StoryView(edition: saved.edition, date: day, story: story, copy: true, scroll: _scroll),
          ),
        ),
      ),
    );
  }
}
