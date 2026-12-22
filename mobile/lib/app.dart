import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'boot.dart';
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

  /// What is left of the phone's [insets] inside that [margin].
  static EdgeInsets _within(EdgeInsets insets, double margin) => insets.copyWith(left: math.max(0, insets.left - margin), right: math.max(0, insets.right - margin));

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
        title: 'Daily News Updates for BCS Preparation',
        navigatorKey: navigator,
        // The phone may end the app behind a news report (see routes.dart).
        restorationScopeId: 'app',
        debugShowCheckedModeBanner: false,
        locale: const Locale('bn'),
        supportedLocales: const [Locale('bn'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: _light,
        darkTheme: _dark,
        themeMode: look.$1,
        builder: (context, page) {
          final media = MediaQuery.of(context);
          final dark = Theme.of(context).brightness == Brightness.dark;
          final margin = math.max(0.0, (media.size.width - _widest) / 2);
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
              systemNavigationBarContrastEnforced: false,
            ),
            child: MediaQuery(
              data: media.copyWith(
                size: Size(media.size.width - 2 * margin, media.size.height),
                padding: _within(media.padding, margin),
                viewPadding: _within(media.viewPadding, margin),
                textScaler: ReaderScaler(media.textScaler, look.$2),
              ),
              child: ColoredBox(
                color: context.palette.tint,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: margin),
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

/// The welcome until the reader has been through it, then the four tabs.
class _First extends StatelessWidget {
  const _First({this.shell});

  final GlobalKey<ShellState>? shell;

  @override
  Widget build(BuildContext context) => context.select((Settings s) => s.welcomed) ? Shell(key: shell) : const WelcomePage();
}
