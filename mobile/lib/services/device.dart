import 'dart:io';

import 'package:flutter/services.dart';

/// How the phone treats the app, which decides whether a notification comes
/// on time (MainActivity.kt).
class PhoneState {
  const PhoneState({this.maker = '', this.sdk = 0, this.free = false, this.restricted = false});

  /// The maker's name in small letters: "samsung", "xiaomi", "realme".
  final String maker;

  /// Android's version as a number: 24 is Android 7, 36 is Android 16.
  final int sdk;

  /// The reader has freed the app from the phone's battery saving.
  final bool free;

  /// The reader, or the phone, lets the app do nothing in the background.
  final bool restricted;
}

/// The feed's first host has a certificate from ISRG Root X1, which phones
/// trust from Android 7.1.1 on. For 7.0 the app brings it along; it adds to
/// the phone's own list and does nothing where the phone has it. Every engine
/// of the app has its own list, so the background check asks for it too.
Future<void> trustNewerRoots(AssetBundle assets) async {
  final pem = await assets.load('assets/ca/isrg_root_x1.pem');
  SecurityContext.defaultContext.setTrustedCertificatesBytes(Uint8List.sublistView(pem));
}

/// What the phone itself does for the app (MainActivity.kt).
abstract final class Device {
  static const _channel = MethodChannel('bcs/system');

  static Future<PhoneState> state() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('state') ?? const {};
      return PhoneState(maker: m['maker'] as String? ?? '', sdk: m['sdk'] as int? ?? 0, free: m['free'] as bool? ?? false, restricted: m['restricted'] as bool? ?? false);
    } on PlatformException {
      return const PhoneState();
    } on MissingPluginException {
      return const PhoneState();
    }
  }

  /// The proxy Android goes through to reach [address], as host:port, or null.
  static Future<String?> proxyTo(Uri address) async {
    try {
      return await _channel.invokeMethod<String>('proxy', '$address');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Has [then] called whenever the phone finds a connection while the app is
  /// open, and once when it is opened with one.
  static void whenOnline(VoidCallback then) => _channel.setMethodCallHandler((call) async {
    if (call.method == 'online') then();
  });

  /// This app's page; false when the phone doesn't show one.
  static Future<bool> openAppSettings() => _open('appSettings');

  /// The page where background work is allowed for an app.
  static Future<bool> openBatterySettings() => _open('batterySettings');

  /// Has Android draw its launch screen for the app in this theme: "dark",
  /// "light" or "system", the phone's own (from Android 12 on).
  static Future<void> launchIn(String theme) async {
    try {
      await _channel.invokeMethod<void>('theme', theme);
    } on PlatformException {
      // It then keeps the phone's theme.
    } on MissingPluginException {
      // Likewise.
    }
  }

  static Future<bool> _open(String page) async {
    try {
      return await _channel.invokeMethod<bool>(page) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
