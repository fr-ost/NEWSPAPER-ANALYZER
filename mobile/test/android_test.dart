import 'dart:io';

import 'package:bcs_daily_news/core/strings.dart';
import 'package:flutter_test/flutter_test.dart';

/// Names that the Dart code, the Kotlin code and Android's own files must
/// agree on. No compiler looks at them, and a wrong one shows only on a phone.
void main() {
  const main = 'android/app/src/main';
  String read(String path) => File(path).readAsStringSync();
  final kotlin = [
    for (final f in Directory('$main/kotlin').listSync(recursive: true))
      if (f is File && f.path.endsWith('.kt')) f.readAsStringSync(),
  ].join('\n');
  final dart = [
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart')) f.readAsStringSync(),
  ].join('\n');
  Set<String> all(String pattern, String text) => {for (final m in RegExp(pattern).allMatches(text)) m[1]!};

  test('every asset the code names is there and goes into the app', () {
    final pubspec = read('pubspec.yaml');
    final named = all(r'''["'](assets/[\w/.-]+\.\w+)["']''', '$kotlin\n$dart');
    expect(named.length, greaterThan(6));
    for (final path in named) {
      expect(File(path).existsSync(), isTrue, reason: path);
      final folder = '${File(path).parent.path}/';
      expect(pubspec.contains('- $folder\n') || pubspec.contains('$path\n'), isTrue, reason: '$path is not listed in pubspec.yaml');
    }
  });

  test('both sides know the same calls', () {
    final channels = all("MethodChannel\\('(bcs/\\w+)'\\)", dart);
    expect(channels, all('"(bcs/\\w+)"', kotlin));
    expect(channels, isNotEmpty);
    final asked = all('_channel\\.invoke(?:Map|List)?Method(?:<[^(]+>)?\\([\'"](\\w+)', dart);
    expect(asked, isNotEmpty);
    expect(asked.difference(all(r'"(\w+)" -> ', kotlin)), isEmpty);
  });

  test("the notices' icon exists and is kept in the release", () {
    final icon = all("_icon = '(\\w+)'", dart).single;
    expect(File('$main/res/drawable/$icon.xml').existsSync(), isTrue);
    expect(read('$main/res/raw/keep.xml'), contains('@drawable/$icon'));
  });

  test('the phone says the same about a saved PDF as the app', () {
    final strings = read('$main/res/values/strings.xml');
    expect(strings, contains('<string name="pdf_saved" translatable="false">${S.pdfSaved}</string>'));
  });

  test('the shipped app allows no plain HTTP and no debugging', () {
    final manifest = read('$main/AndroidManifest.xml');
    expect(manifest, contains('android:usesCleartextTraffic="false"'));
    expect(manifest, isNot(contains('android:debuggable')));
    expect(manifest, isNot(contains('networkSecurityConfig')));
  });
}
