import 'dart:convert';
import 'dart:io';

import 'package:bcs_daily_news/core/links.dart';
import 'package:bcs_daily_news/data/feed.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// The engine's tests read the same file.
final cases = jsonDecode(File('../tests/app_settings_cases.json').readAsStringSync()) as Map;

void main() {
  for (final (name, rule) in [('bases', FeedClient.isBase), ('update', isUpdatePage), ('own', isOwnPage)]) {
    test('only the owner\'s addresses count: $name', () {
      bool passes(Object? url) => switch (webUri(url)) {
        final u? => rule(u),
        _ => false,
      };
      for (final url in (cases[name] as Map)['good'] as List) {
        expect(passes(url), isTrue, reason: '$url');
      }
      for (final url in (cases[name] as Map)['bad'] as List) {
        expect(passes(url), isFalse, reason: '$url');
      }
    });
  }

  test('settings nobody expected break nothing', () {
    for (final odd in [
      null,
      5,
      'text',
      const [],
      {'bases': 5, 'share_url': 5, 'android': 'x', 'notice': 'y'},
      {
        'bases': [null, 5, {}],
        'android': {'latest_code': '3', 'min_code': true, 'latest_name': 'v2', 'url': 5},
        'notice': {'id': 5, 'title': null},
      },
    ]) {
      final info = RemoteInfo.fromJson(odd);
      expect(info.bases, isEmpty);
      expect((info.shareUrl, info.latestCode, info.latestName, info.minCode, info.updateUrl, info.notice), (null, 0, null, 0, null, null));
    }
  });

  test('the first three addresses that count', () {
    final good = [for (var i = 0; i < 5; i++) 'https://f$i.shahriarahmed.net/v1/'];
    expect(
      RemoteInfo.fromJson({
        'bases': ['https://evil.example/v1/', ...good],
      }).bases,
      [for (final u in good.take(3)) Uri.parse(u)],
    );
  });
}
