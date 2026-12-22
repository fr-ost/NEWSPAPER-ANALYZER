import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The phone's text size times the reader's own choice, up to double size.
/// The phone's part may not be linear: Android 14 makes large text grow less
/// than small text.
class ReaderScaler extends TextScaler {
  ReaderScaler(this.phone, this.factor) : textScaleFactor = _scale(phone, factor, 14) / 14;

  final TextScaler phone;
  final double factor;

  /// Fixed here, because [phone] always answers with the size the phone has
  /// at that moment: by this number Flutter sees whether the size has changed
  /// and the pages must be laid out anew.
  @override
  final double textScaleFactor;

  static const _most = 2.0;

  static double _scale(TextScaler phone, double factor, double size) => math.min(phone.scale(size) * factor, size * _most);

  @override
  double scale(double fontSize) => _scale(phone, factor, fontSize);

  @override
  bool operator ==(Object other) => other is ReaderScaler && other.phone == phone && other.factor == factor;

  @override
  int get hashCode => Object.hash(phone, factor);
}
