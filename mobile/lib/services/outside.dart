/// What leaves the app: links, mail and shares. Each is something the reader
/// asked for, and goes to an app the reader has.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/strings.dart';

/// How links are opened; a test puts its own in place.
@visibleForTesting
Future<bool> Function(Uri uri, LaunchMode mode) launcher = (uri, mode) => launchUrl(uri, mode: mode);

/// The second tap of a double one comes before the first has shown anything.
/// Within this time it opens nothing more; a test sets it.
@visibleForTesting
Duration doubleTap = const Duration(seconds: 1);

Uri? _opened;
final _since = Stopwatch()..start();

/// Opens [uri]. A news report opens in a browser tab over the app, so that
/// Back returns to the story; with [ownApp] a social page or a mail opens in
/// the app that belongs to it. If the phone has nothing for it, the address
/// goes to the clipboard and a line says so.
Future<void> openLink(BuildContext context, Uri uri, {bool ownApp = false}) async {
  if (uri == _opened && _since.elapsed < doubleTap) return;
  _opened = uri;
  _since.reset();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final modes = ownApp || !(uri.isScheme('https') || uri.isScheme('http')) ? const [LaunchMode.externalApplication] : const [LaunchMode.inAppBrowserView, LaunchMode.externalApplication];
  for (final mode in modes) {
    try {
      if (await launcher(uri, mode)) return;
    } on PlatformException {
      // The next way.
    }
  }
  await copyText(uri.isScheme('mailto') ? uri.path : uri.toString());
  messenger?.showSnackBar(const SnackBar(content: Text(S.errLink)));
}

Future<void> copyText(String text) => Clipboard.setData(ClipboardData(text: text));

/// A mail to [to], ready for the reader to finish and send.
Uri mailTo(String to, {String subject = '', String body = ''}) {
  final parts = [if (subject.isNotEmpty) 'subject=${Uri.encodeComponent(subject)}', if (body.isNotEmpty) 'body=${Uri.encodeComponent(body)}'];
  return Uri.parse('mailto:$to${parts.isEmpty ? '' : '?${parts.join('&')}'}');
}

/// How a share is handed to the phone; a test puts its own in place.
@visibleForTesting
Future<void> Function(ShareParams params) sharer = (params) async => SharePlus.instance.share(params);

Future<void> shareText(String text, {String? subject}) => sharer(ShareParams(text: text, subject: subject));

/// Shares the file at [path], such as an edition's PDF.
Future<void> shareFile(String path, {required String type, String? text}) => sharer(
  ShareParams(
    files: [XFile(path, mimeType: type)],
    text: text,
  ),
);

/// Shares a picture made by the app.
Future<void> sharePicture(Uint8List png, {required String name, required String text}) async {
  final dir = Directory(p.join((await getTemporaryDirectory()).path, 'share'));
  await dir.create(recursive: true);
  final file = File(p.join(dir.path, name));
  await file.writeAsBytes(png, flush: true);
  await shareFile(file.path, type: 'image/png', text: text);
}
