import 'dart:io';
import 'dart:ui' as ui;

import 'package:bcs_daily_news/ui/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Where to write pictures of the screens; nothing is written without it.
final shotsDir = Platform.environment['SHOTS_DIR'];

/// Shows [child] as a phone would and, with SHOTS_DIR set, saves a picture.
Future<void> shoot(
  WidgetTester tester,
  String name,
  Widget child, {
  bool dark = false,
  bool bold = false,
  Size size = const Size(360, 800),
  double textScale = 1,
  double pixelRatio = 2,
  Duration settle = const Duration(milliseconds: 600),
}) async {
  tester.view.physicalSize = size * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTheme(dark ? Brightness.dark : Brightness.light),
        builder: (context, home) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale), boldText: bold),
          child: home!,
        ),
        home: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(settle);
  await savePicture(tester, key, name, pixelRatio);
}

Future<void> savePicture(WidgetTester tester, GlobalKey key, String name, double pixelRatio) async {
  if (shotsDir == null) return;
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$shotsDir/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
  });
}
