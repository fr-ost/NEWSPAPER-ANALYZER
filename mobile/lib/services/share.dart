/// The texts the reader sends to others, and the addresses in them.
library;

import '../core/bn.dart';
import '../core/links.dart';
import '../core/strings.dart';
import '../data/feed.dart';
import '../data/models.dart';
import '../domain/quiz.dart';
import 'outside.dart';

/// Where a shared text leads: the store's page once there is one, until then
/// the Telegram channel.
String shareUrl(RemoteInfo info) => '${info.shareUrl ?? channelUrl}';

/// With the report's own address: the summary doesn't stand for it. [date] is
/// the day of the edition the story is from.
Future<void> shareStory(Story story, DateTime date, RemoteInfo info) =>
    shareText(S.shareStory(story.headline, bnDate(date), '${story.sources.firstOrNull?.uri ?? shareUrl(info)}'), subject: story.headline);

Future<void> shareEdition(Edition e, RemoteInfo info) => shareText(S.shareEdition(bnDate(e.date), e.stories.length, e.mcqs.length, shareUrl(info)), subject: S.appLine);

Future<void> shareApp(RemoteInfo info) => shareText(S.shareApp(shareUrl(info)), subject: S.appLine);

/// The line that goes with a result's picture.
String resultText(Quiz quiz, Score score, RemoteInfo info) => '${S.resultOf(quiz.title, score.total, score.right)}\n${shareUrl(info)}';
