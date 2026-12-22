import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The phone's text size times the reader's own choice, up to double size.
/// The phone's part may not be linear: Android 14 makes large text grow less
/// than small text.
class ReaderScaler extends TextScaler {
  const ReaderScaler(this.phone, this.factor);

  final TextScaler phone;
  final double factor;

  static const _most = 2.0;

  @override
  double scale(double fontSize) => math.min(phone.scale(fontSize) * factor, fontSize * _most);

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) => other is ReaderScaler && other.phone == phone && other.factor == factor;

  @override
  int get hashCode => Object.hash(phone, factor);
}
