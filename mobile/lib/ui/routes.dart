/// The ways from page to page.
///
/// The phone may end the app while the reader looks at a news report in the
/// browser. Every page here can then be opened again where they were: a page
/// takes only names (an edition's key, a story's id) and finds the rest by
/// itself, and its route is one Flutter can build again from those names.
library;

import 'package:material_ui/material_ui.dart';

import 'pages/about_page.dart';
import 'pages/contact_page.dart';
import 'pages/developer_page.dart';
import 'pages/edition_page.dart';
import 'pages/help_page.dart';
import 'pages/licences_page.dart';
import 'pages/month_page.dart';
import 'pages/privacy_page.dart';
import 'pages/quiz_page.dart';
import 'pages/reader_page.dart';
import 'pages/saved_page.dart';
import 'pages/saved_story_page.dart';
import 'pages/settings_page.dart';
import 'pages/weekly_page.dart';
import 'widgets/awake.dart';
import 'widgets/paper.dart';

/// `Go.of(context).story('2026-12-22', 's1')`.
extension type const Go(NavigatorState _nav) {
  Go.of(BuildContext context) : this(Navigator.of(context));

  /// The page of one edition, as on the front page.
  void edition(String key) => _nav.restorablePush(_edition, arguments: key);

  /// The reader, at the story [id] or at the edition's first.
  void story(String edition, [String? id]) => _nav.restorablePush(_reader, arguments: [edition, ?id]);

  /// The quiz named [id] (see quizId), at a question if one is given.
  void quiz(String id, {String? question}) => _nav.restorablePush(_quiz, arguments: [id, ?question]);

  /// The same in place of the page that is open now.
  void quizInstead(String id) => _nav.restorablePushReplacement(_quiz, arguments: [id]);

  /// The week's revision in the edition [key].
  void weekly(String key) => _nav.restorablePush(_weekly, arguments: key);

  /// A month's revision, yyyy-MM.
  void month(String month) => _nav.restorablePush(_month, arguments: month);

  void saved() => _nav.restorablePush(_saved);

  /// The reader's own copy of the story [id], for one that is in no edition
  /// on the phone.
  void savedStory(String id) => _nav.restorablePush(_savedStory, arguments: id);
  void settings() => _nav.restorablePush(_settings);

  /// What to do when no notification comes.
  void help() => _nav.restorablePush(_help);
  void about() => _nav.restorablePush(_about);
  void developer() => _nav.restorablePush(_developer);
  void privacy() => _nav.restorablePush(_privacy);

  /// The developer's addresses and the list of news sources.
  void contact() => _nav.restorablePush(_contact);
  void licences() => _nav.restorablePush(_licences);

  /// The licences of one package, by its name.
  void licence(String package) => _nav.restorablePush(_licence, arguments: package);

  /// Back to the four tabs.
  void home() => _nav.popUntil((r) => r.isFirst);

  static Route<void> _page(Widget page) => MaterialPageRoute(
    builder: (_) => Awake(child: AboveButtons(page: page)),
  );

  @pragma('vm:entry-point')
  static Route<void> _edition(BuildContext _, Object? a) => _page(EditionPage(edition: a! as String));

  @pragma('vm:entry-point')
  static Route<void> _reader(BuildContext _, Object? a) {
    final names = (a! as List).cast<String>();
    return _page(ReaderPage(edition: names.first, story: names.elementAtOrNull(1)));
  }

  @pragma('vm:entry-point')
  static Route<void> _quiz(BuildContext _, Object? a) {
    final names = (a! as List).cast<String>();
    return _page(QuizPage(quiz: names.first, question: names.elementAtOrNull(1)));
  }

  @pragma('vm:entry-point')
  static Route<void> _weekly(BuildContext _, Object? a) => _page(WeeklyPage(edition: a! as String));

  @pragma('vm:entry-point')
  static Route<void> _month(BuildContext _, Object? a) => _page(MonthPage(month: a! as String));

  @pragma('vm:entry-point')
  static Route<void> _saved(BuildContext _, Object? _) => _page(const SavedPage());

  @pragma('vm:entry-point')
  static Route<void> _savedStory(BuildContext _, Object? a) => _page(SavedStoryPage(a! as String));

  @pragma('vm:entry-point')
  static Route<void> _settings(BuildContext _, Object? _) => _page(const SettingsPage());

  @pragma('vm:entry-point')
  static Route<void> _help(BuildContext _, Object? _) => _page(const HelpPage());

  @pragma('vm:entry-point')
  static Route<void> _about(BuildContext _, Object? _) => _page(const AboutPage());

  @pragma('vm:entry-point')
  static Route<void> _developer(BuildContext _, Object? _) => _page(const DeveloperPage());

  @pragma('vm:entry-point')
  static Route<void> _privacy(BuildContext _, Object? _) => _page(const PrivacyPage());

  @pragma('vm:entry-point')
  static Route<void> _contact(BuildContext _, Object? _) => _page(const ContactPage());

  @pragma('vm:entry-point')
  static Route<void> _licences(BuildContext _, Object? _) => _page(const LicencesPage());

  @pragma('vm:entry-point')
  static Route<void> _licence(BuildContext _, Object? a) => _page(LicencePage(package: a! as String));
}
