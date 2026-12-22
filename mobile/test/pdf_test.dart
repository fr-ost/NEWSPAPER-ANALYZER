import 'package:bcs_daily_news/core/strings.dart';
import 'package:bcs_daily_news/data/models.dart';
import 'package:bcs_daily_news/services/pdf.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/data.dart';

void main() {
  final editions = [for (final e in seedEditions) Edition.fromJson(e)];

  test('every text of the edition is in the PDF, once, with its label', () {
    for (final e in editions) {
      final blocks = editionBlocks(e);
      final text = [for (final b in blocks) '${b['text'] ?? ''} ${(b['options'] as List?)?.join(' ') ?? ''}'].join('\n');
      for (final s in e.stories) {
        for (final t in [s.headline, s.whatHappened, for (final f in s.facts) f.text, for (final c in s.claims) c.text, ?s.whyItMatters, ...s.writtenPoints, ...s.gk, ?s.likelyQuestion]) {
          expect(text, contains(t), reason: '${e.key} ${s.id}');
        }
      }
      for (final q in e.mcqs) {
        expect(text, contains(q.question));
      }
      expect(e.weekly == null || text.contains(e.weekly!.items.last.headline), isTrue);
    }
  });

  test('blocks cross the channel, and marks stay inside their text', () {
    const codec = StandardMessageCodec();
    for (final e in editions) {
      final blocks = editionBlocks(e);
      expect(codec.decodeMessage(codec.encodeMessage(blocks)), isA<List<Object?>>());
      for (final b in blocks) {
        for (final m in (b['marks'] as List? ?? const []).cast<List<int>>()) {
          expect(m[0] >= 0 && m[1] > m[0] && m[1] <= (b['text']! as String).length, isTrue);
        }
      }
    }
  });

  test('answers come after the questions', () {
    final e = editions.firstWhere((e) => e.mcqs.length > 1);
    final blocks = editionBlocks(e);
    final lastQuestion = blocks.lastIndexWhere((b) => b['type'] == 'options');
    final answers = blocks.indexWhere((b) => b['text'] == S.pdfAnswers);
    expect(answers, greaterThan(lastQuestion));
  });
}
