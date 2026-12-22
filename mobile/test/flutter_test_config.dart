import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the app's real fonts, so widget tests lay out and draw real Bengali.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<ByteData> read(String path) async => ByteData.sublistView(await File(path).readAsBytes());
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(read(f));
    }
    await loader.load();
  }

  await load('Anek', [
    for (final w in ['Medium', 'SemiBold']) 'assets/fonts/AnekBangla-$w.ttf',
  ]);
  await load('AnekHead', [
    for (final w in ['SemiBold', 'Bold']) 'assets/fonts/AnekBangla_SemiCondensed-$w.ttf',
  ]);
  await load('NotoSerifBengali', [
    for (final w in ['Regular', 'Medium']) 'assets/fonts/NotoSerifBengali-$w.ttf',
  ]);
  await load('NotoDate', ['assets/fonts/NotoSerifBengali-Black-digits.ttf']);
  final root = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (root != null && icons.existsSync()) await load('MaterialIcons', [icons.path]);
  await testMain();
}
