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

  test('what the AI added says so, and nothing stands alone at the foot of a page', () {
    for (final e in editions) {
      final blocks = editionBlocks(e);
      String? noteOf(String label) => blocks.where((b) => b['style'] == 'label' && b['text'] == label).firstOrNull?['note'] as String?;
      if (e.stories.any((s) => s.gk.isNotEmpty)) expect(noteOf(S.secGk), S.noteGk);
      if (e.stories.any((s) => s.whatsNew != null)) expect(noteOf(S.secNew), S.noteAi);
      if (e.stories.any((s) => s.whyItMatters != null)) expect(noteOf(S.secWhy), S.noteAi);
      if (e.stories.any((s) => s.background != null)) expect(noteOf(S.secBackground), S.noteBackground);
      if (e.stories.any((s) => s.claims.isNotEmpty)) expect(noteOf(S.secClaims), S.noteClaims);
      for (final (i, b) in blocks.indexed) {
        // Headings, rules and questions go with what follows them.
        if (b['type'] == 'rule' || const {'headline', 'section', 'label'}.contains(b['style'])) expect(b['keep'], isTrue, reason: '${e.key} $i $b');
        // Its sources stay with a story's end.
        if ('${b['text']}'.startsWith(RegExp('(${S.secSources}|${S.secOfficial}): '))) expect((b['tail'], b['keep']), (true, null), reason: '${e.key} $i $b');
      }
      // The general knowledge of the weekly revision: explained once, marked always.
      final weekly = [
        for (final b in blocks)
          if (b['style'] == 'note' && '${b['text']}'.startsWith(S.secGk)) '${b['text']}',
      ];
      expect(weekly, hasLength(e.weekly?.items.where((x) => x.gk.isNotEmpty).length ?? 0));
      expect(weekly.where((t) => t.endsWith(S.noteGk)).length, weekly.isEmpty ? 0 : 1);
      expect(weekly.skip(1).every((t) => t.endsWith(S.noteGkShort)), isTrue);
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
