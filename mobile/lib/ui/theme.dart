/// Colours, type and measures. The look comes from two things every candidate
/// knows: the morning paper, and the answer sheet of the preliminary test,
/// which is printed in magenta and filled in with a black pen.
library;

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

/// Space at the left and right of a page, and the column of a row that holds
/// its bubble.
const gutter = 20.0;
const bubbleColumn = 44.0;

@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.paper,
    required this.sheet,
    required this.tint,
    required this.rule,
    required this.line,
    required this.green,
    required this.onGreen,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.onInk,
    required this.red,
    required this.marker,
    required this.okTint,
    required this.badTint,
    required this.print,
    required this.printRule,
    required this.printTint,
  });

  /// The page, a white sheet lying on it, and a pale panel.
  final Color paper;
  final Color sheet;
  final Color tint;

  /// A hairline between rows, and the outline of something to press.
  final Color rule;
  final Color line;

  /// What can be pressed, headings of sections, and right answers.
  final Color green;
  final Color onGreen;

  /// Text: main, secondary and small notes. The main ink also fills a bubble,
  /// with [onInk] for the letter on it.
  final Color ink;
  final Color ink2;
  final Color ink3;
  final Color onInk;

  /// Wrong answers, unverified claims and failures.
  final Color red;

  /// The highlighter.
  final Color marker;
  final Color okTint;
  final Color badTint;

  /// The answer sheet's own printing: its rings, its hairlines and the band
  /// on every other row.
  final Color print;
  final Color printRule;
  final Color printTint;

  static const light = Palette(
    paper: Color(0xFFFBFDFB),
    sheet: Color(0xFFFFFFFF),
    tint: Color(0xFFEDF4F0),
    rule: Color(0xFFC9DAD1),
    line: Color(0xFF6E8B7E),
    green: Color(0xFF00694A),
    onGreen: Color(0xFFFFFFFF),
    ink: Color(0xFF12201A),
    ink2: Color(0xFF4A5D55),
    ink3: Color(0xFF5B6D66),
    onInk: Color(0xFFFFFFFF),
    red: Color(0xFFC81D33),
    marker: Color(0xFFFFE45C),
    okTint: Color(0xFFDDF3E8),
    badTint: Color(0xFFFDE7EA),
    print: Color(0xFFD6157F),
    printRule: Color(0xFFF3BFDB),
    printTint: Color(0xFFFDEFF7),
  );

  static const dark = Palette(
    paper: Color(0xFF0C1411),
    sheet: Color(0xFF121D18),
    tint: Color(0xFF17271F),
    rule: Color(0xFF2B4439),
    line: Color(0xFF5F8E79),
    green: Color(0xFF5CCBA0),
    onGreen: Color(0xFF0C1411),
    ink: Color(0xFFE7F1EC),
    ink2: Color(0xFFA9BDB4),
    ink3: Color(0xFF8A9F96),
    onInk: Color(0xFF0C1411),
    red: Color(0xFFFF7A88),
    marker: Color(0xFF504A1E),
    okTint: Color(0xFF14352A),
    badTint: Color(0xFF3A1A20),
    print: Color(0xFFE879B9),
    printRule: Color(0xFF4F2C40),
    printTint: Color(0xFF17271F),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => other == null || t < 0.5 ? this : other;
}

extension PaletteOf on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;

  /// The phone's own bars over and under a page that ends in the colour
  /// [foot], the paper's unless given. Up to Android 14 the app stops above
  /// the phone's buttons; without a colour the window would show behind them,
  /// and that is as light or dark as the phone, not as the app.
  SystemUiOverlayStyle phoneBars({Color? foot}) {
    final dark = Theme.of(this).brightness == Brightness.dark;
    return (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: foot ?? palette.paper,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
  }
}

/// Text styles, without colour. Anek Bangla speaks for the paper: headlines,
/// labels, buttons. Noto Serif Bengali is the textbook voice of running text.
/// Bengali vowel signs need the tall lines.
abstract final class Type {
  static const _anek = 'Anek';
  static const _head = 'AnekHead';
  static const _serif = 'NotoSerifBengali';

  // Anek has far more room above its letters than below: without this every
  // text sits too high in its line, by another amount at each size.
  static const _even = TextLeadingDistribution.even;

  /// The day of the month on the front page, and a score. Set in a box of
  /// 58 by [NumeralBox], since the letters are far lower than the line.
  static const numeral = TextStyle(fontFamily: 'NotoDate', fontWeight: FontWeight.w900, fontSize: 72, height: 1, leadingDistribution: _even);

  /// The paper's name over the front page.
  static const nameplate = TextStyle(fontFamily: _head, fontWeight: FontWeight.w700, fontSize: 18, height: 1.42, wordSpacing: 1.2, leadingDistribution: _even);

  /// A story's headline in the reader and at the top of the front page, and a
  /// page's own title; [titleLong] for a headline over 90 letters.
  static const title = TextStyle(fontFamily: _head, fontWeight: FontWeight.w700, fontSize: 24, height: 1.36, wordSpacing: 1.7, leadingDistribution: _even);
  static const titleLong = TextStyle(fontFamily: _head, fontWeight: FontWeight.w700, fontSize: 20, height: 1.42, wordSpacing: 1.4, leadingDistribution: _even);

  /// The heading of a block: the weekday, "আজকের অনুশীলনী".
  static const heading = titleLong;

  /// A headline in a list, and in the archive's denser list.
  static const headline = TextStyle(fontFamily: _head, fontWeight: FontWeight.w700, fontSize: 18, height: 1.42, wordSpacing: 1.2, leadingDistribution: _even);
  static const headlineSmall = TextStyle(fontFamily: _head, fontWeight: FontWeight.w600, fontSize: 16.5, height: 1.45, wordSpacing: 1.1, leadingDistribution: _even);

  /// A question of a quiz.
  static const question = TextStyle(fontFamily: _head, fontWeight: FontWeight.w600, fontSize: 20, height: 1.45, wordSpacing: 1.4, leadingDistribution: _even);

  /// The heading of a part of a story, in green.
  static const label = TextStyle(fontFamily: _head, fontWeight: FontWeight.w700, fontSize: 15.5, height: 1.5, wordSpacing: 1.1, leadingDistribution: _even);

  static const body = TextStyle(fontFamily: _serif, fontWeight: FontWeight.w400, fontSize: 16.5, height: 1.7, leadingDistribution: _even);
  static const bodyStrong = TextStyle(fontFamily: _serif, fontWeight: FontWeight.w500, fontSize: 16.5, height: 1.7, leadingDistribution: _even);

  /// The lines under the first headline, and an answer to choose.
  static const excerpt = TextStyle(fontFamily: _serif, fontWeight: FontWeight.w400, fontSize: 15.5, height: 1.65, leadingDistribution: _even);
  static const option = TextStyle(fontFamily: _serif, fontWeight: FontWeight.w400, fontSize: 16.5, height: 1.5, leadingDistribution: _even);

  /// Buttons, links and the rows of a settings page.
  static const button = TextStyle(fontFamily: _anek, fontWeight: FontWeight.w600, fontSize: 15.5, height: 1.4, wordSpacing: 0.6, leadingDistribution: _even);
  static const ui = TextStyle(fontFamily: _anek, fontWeight: FontWeight.w500, fontSize: 15.5, height: 1.5, wordSpacing: 0.6, leadingDistribution: _even);

  /// Small lines: subject, date, counts, where a part comes from.
  static const meta = TextStyle(fontFamily: _anek, fontWeight: FontWeight.w500, fontSize: 13, height: 1.5, wordSpacing: 0.5, leadingDistribution: _even);
  static const metaStrong = TextStyle(fontFamily: _anek, fontWeight: FontWeight.w600, fontSize: 13, height: 1.5, wordSpacing: 0.5, leadingDistribution: _even);

  /// The letter in a bubble.
  static const bubble = TextStyle(fontFamily: _anek, fontWeight: FontWeight.w600, height: 1, leadingDistribution: _even);
}

/// The style for [headline] where it leads: a long one is set smaller, so
/// that it doesn't fill the screen.
TextStyle titleStyle(String headline) => headline.length > 90 ? Type.titleLong : Type.title;

/// Material's own type spaces its letters out, which is made for Latin ones;
/// Bengali letters hang side by side from one line.
final _typography = () {
  TextTheme tight(TextTheme t) => t.apply(letterSpacingFactor: 0);
  return Typography.material2021().copyWith(englishLike: tight(Typography.englishLike2021), dense: tight(Typography.dense2021), tall: tight(Typography.tall2021));
}();

/// The app's theme. No text colour in it is translucent: Bengali letters
/// overlap along their head line, and the overlaps would show.
ThemeData appTheme(Brightness brightness) {
  final p = brightness == Brightness.light ? Palette.light : Palette.dark;
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF00694A), brightness: brightness).copyWith(
    primary: p.green,
    onPrimary: p.onGreen,
    primaryContainer: p.tint,
    onPrimaryContainer: p.ink,
    secondary: p.ink,
    onSecondary: p.onInk,
    secondaryContainer: p.tint,
    onSecondaryContainer: p.ink,
    error: p.red,
    onError: p.onGreen,
    surface: p.paper,
    onSurface: p.ink,
    onSurfaceVariant: p.ink2,
    outline: p.line,
    outlineVariant: p.rule,
    surfaceContainerLowest: p.sheet,
    surfaceContainerLow: p.sheet,
    surfaceContainer: p.sheet,
    surfaceContainerHigh: p.sheet,
    surfaceContainerHighest: p.tint,
    surfaceTint: Colors.transparent,
  );
  const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10)));
  return ThemeData(
    colorScheme: scheme,
    typography: _typography,
    scaffoldBackgroundColor: p.paper,
    canvasColor: p.paper,
    fontFamily: 'Anek',
    splashFactory: InkRipple.splashFactory,
    splashColor: p.green.withValues(alpha: 0.10),
    highlightColor: p.green.withValues(alpha: 0.05),
    extensions: [p],
    textTheme: TextTheme(
      bodyLarge: Type.body.copyWith(color: p.ink),
      bodyMedium: Type.ui.copyWith(color: p.ink),
      bodySmall: Type.meta.copyWith(color: p.ink3),
      titleLarge: Type.title.copyWith(color: p.ink),
      titleMedium: Type.button.copyWith(color: p.ink),
      labelLarge: Type.button,
    ),
    dividerTheme: DividerThemeData(color: p.rule, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.green,
        foregroundColor: p.onGreen,
        disabledBackgroundColor: p.tint,
        disabledForegroundColor: p.ink3,
        textStyle: Type.button,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        shape: shape,
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.green,
        disabledForegroundColor: p.ink3,
        side: BorderSide(color: p.line),
        textStyle: Type.button,
        minimumSize: const Size(64, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.green,
        disabledForegroundColor: p.ink3,
        textStyle: Type.button,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: shape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: p.ink, minimumSize: const Size(48, 48)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.onGreen : p.line),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.green : p.sheet),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.green : p.line),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.ink,
      contentTextStyle: Type.ui.copyWith(color: p.onInk),
      actionTextColor: brightness == Brightness.light ? p.marker : const Color(0xFF00694A),
      behavior: SnackBarBehavior.floating,
      shape: shape,
      elevation: 0,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.sheet,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.rule),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      showDragHandle: true,
      dragHandleColor: p.line,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.sheet,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: Type.headline.copyWith(color: p.ink),
      contentTextStyle: Type.ui.copyWith(color: p.ink2),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.green, linearTrackColor: p.tint, circularTrackColor: Colors.transparent),
    textSelectionTheme: TextSelectionThemeData(cursorColor: p.green, selectionHandleColor: p.green, selectionColor: p.green.withValues(alpha: 0.24)),
  );
}
