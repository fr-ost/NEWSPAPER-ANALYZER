import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'boot.dart';
import 'core/strings.dart';
import 'data/settings.dart';
import 'services/notices.dart';
import 'ui/pages/welcome_page.dart';
import 'ui/scale.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

/// The app itself: what every page can reach, the theme, the text size and
/// the first page.
class App extends StatelessWidget {
  const App({required this.boot, required this.notices, this.navigator, this.shell, this.home, super.key});

  final Boot boot;
  final Notices notices;
  final GlobalKey<NavigatorState>? navigator;
  final GlobalKey<ShellState>? shell;

  /// Another first page, for a test.
  final Widget? home;

  /// On a wider screen, such as a tablet's or that of a phone held sideways,
  /// the app is a sheet of paper in the middle: longer lines are hard to read.
  static const _widest = 640.0;

  static final _light = appTheme(Brightness.light);
  static final _dark = appTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) => MultiProvider(
    providers: [
      Provider.value(value: boot),
      Provider.value(value: notices),
      ChangeNotifierProvider.value(value: boot.settings),
      ChangeNotifierProvider.value(value: boot.library),
      ChangeNotifierProvider.value(value: boot.sync),
    ],
    child: Selector<Settings, (ThemeMode, double)>(
      selector: (_, s) => (s.themeMode, s.textSize),
      builder: (context, look, _) => MaterialApp(
        title: S.appName,
        navigatorKey: navigator,
        // The phone may end the app behind a news report (see routes.dart).
        restorationScopeId: 'app',
        debugShowCheckedModeBanner: false,
        locale: const Locale('bn'),
        supportedLocales: const [Locale('bn'), Locale('en')],
        localizationsDelegates: const [_WordsDelegate(), ...GlobalMaterialLocalizations.delegates],
        theme: _light,
        darkTheme: _dark,
        themeMode: look.$1,
        // Half-way between the two, words and paper have the same grey.
        themeAnimationStyle: AnimationStyle.noAnimation,
        builder: (context, page) {
          final media = MediaQuery.of(context);
          // Nor does it reach under a camera or the phone's buttons at a side.
          final margin = math.max(0.0, (media.size.width - _widest) / 2);
          final left = math.max(margin, media.padding.left), right = math.max(margin, media.padding.right);
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: context.phoneBars(),
            child: MediaQuery(
              data: media.copyWith(
                size: Size(media.size.width - left - right, media.size.height),
                padding: media.padding.copyWith(left: 0, right: 0),
                viewPadding: media.viewPadding.copyWith(left: 0, right: 0),
                textScaler: ReaderScaler(media.textScaler, look.$2),
              ),
              child: ColoredBox(
                color: context.palette.tint,
                child: Padding(
                  padding: EdgeInsets.only(left: left, right: right),
                  child: page,
                ),
              ),
            ),
          );
        },
        home: home ?? _First(shell: shell),
      ),
    ),
  );
}

/// What Material's own parts say, in the app's words where TalkBack would
/// call a sheet "dialogue" and its handle "reject": each sheet has a heading
/// that says what it is. No page shows a date or a number of Material's.
class _Words extends MaterialLocalizationBn {
  _Words()
    : super(
        fullYearFormat: _date,
        compactDateFormat: _date,
        shortDateFormat: _date,
        mediumDateFormat: _date,
        longDateFormat: _date,
        yearMonthFormat: _date,
        shortMonthDayFormat: _date,
        decimalFormat: _number,
        twoDigitZeroPaddedFormat: _number,
      );

  static final _date = DateFormat(), _number = NumberFormat();

  @override
  String get dialogLabel => '';

  @override
  String get modalBarrierDismissLabel => S.btnClose;
}

class _WordsDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  const _WordsDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'bn';

  @override
  Future<MaterialLocalizations> load(Locale locale) => SynchronousFuture(_Words());

  @override
  bool shouldReload(_WordsDelegate old) => false;
}

/// The welcome until the reader has been through it, then the four tabs.
class _First extends StatelessWidget {
  const _First({this.shell});

  final GlobalKey<ShellState>? shell;

  @override
  Widget build(BuildContext context) => context.select((Settings s) => s.welcomed) ? Shell(key: shell) : const WelcomePage();
}
