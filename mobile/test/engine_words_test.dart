import 'dart:io';

import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/feed.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/data.dart';

/// A pushed notification (app/push.py) and the one the app raises itself when
/// it finds the edition replace each other, so both must read the same. The
/// check lives here and not among the engine's tests, because those run before
/// the morning edition: a changed word in the app must never hold that up.
void main() {
  test('the engine words a pushed notification as the app does', () {
    final push = File('../app/push.py').readAsStringSync();
    expect(S.notifTitle('X'), 'বিসিএস দৈনিক ব্রিফিং · X');
    expect(S.todayExtra, 'অতিরিক্ত আপডেট');
    expect(push, contains("{'অতিরিক্ত আপডেট' if extra else 'বিসিএস দৈনিক ব্রিফিং'} · {_day_month(edition)}"));
    expect(S.notifBody('H', 5, 3, weekly: true), 'H · ৫টি খবর · ৩টি প্রশ্ন, সঙ্গে সাপ্তাহিক রিভিশন');
    expect(S.notifBody('H', 5, 0, weekly: false), 'H · ৫টি খবর');
    expect(push, contains('counts = f"{bn_num(len(stories))}টি খবর"'));
    expect(push, contains("counts += f\" · {bn_num(len(edition['mcqs']))}টি প্রশ্ন\""));
    expect(push, contains('counts += ", সঙ্গে সাপ্তাহিক রিভিশন"'));
    expect(push, contains('body = f"{headline} · {counts}" if headline else counts'));
  });

  test('of what the engine calls incomplete, only the news is a matter for the first page', () {
    final pipeline = File('../app/pipeline.py').readAsStringSync();
    bool partial(String reason) => Edition.fromJson({
      ...seedEditions.first,
      'partial_reasons': [reason],
    }).partial;
    for (final (reason, news) in [
      ('AI মডেলের ফ্রি কোটা/অনুরোধ-সীমা শেষ হওয়ায় সব খবর বিশ্লেষণ করা যায়নি।', true),
      ('AI মডেলে ত্রুটির কারণে বিশ্লেষণ অসম্পূর্ণ।', true),
      ('প্রাথমিক বাছাই (screening) সম্পূর্ণ হয়নি।', true),
      ('AI কোটা/ত্রুটির কারণে MCQ তৈরি করা যায়নি।', false),
      ('AI কোটা শেষ হওয়ায় MCQ তৈরি করা যায়নি।', false),
      ('MCQ তৈরিতে ত্রুটি হয়েছে।', false),
    ]) {
      expect(pipeline, contains(reason));
      expect(partial(reason), news, reason: reason);
    }
  });

  test("after the morning edition jsDelivr renews the very copies the app asks for", () {
    // It keeps one for each spelling of an address, and GitHub calls the
    // repository NEWSPAPER-ANALYZER.
    final jobs = File('../.github/workflows/daily-briefing.yml').readAsStringSync();
    expect(jobs, contains(r'"https://purge.jsdelivr.net/gh/${GITHUB_REPOSITORY,,}@${GITHUB_REF_NAME}/${file}"'));
    final copy = defaultBases.firstWhere((b) => b.host == 'cdn.jsdelivr.net');
    expect(copy.path, '/gh/fr-ost/newspaper-analyzer@main/feed/v1/');
    expect(copy.path, copy.path.toLowerCase());
  });
}
