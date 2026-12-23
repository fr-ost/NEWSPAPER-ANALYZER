/// An edition as an A4 PDF. What goes in is decided here, as a list of
/// blocks; PdfMaker.kt on the Android side lays them out, because only the
/// phone's own text engine joins Bengali letters properly in a PDF.
library;

import 'package:flutter/services.dart';

import '../core/bn.dart';
import '../core/figures.dart';
import '../core/links.dart';
import '../core/strings.dart';
import '../data/models.dart';
import '../domain/quiz.dart';

typedef Block = Map<String, Object?>;

/// The finished file.
class PdfFile {
  const PdfFile({required this.name, required this.path, required this.pages});

  final String name;
  final String path;
  final int pages;
}

class PdfService {
  const PdfService([this._channel = const MethodChannel('bcs/pdf')]);

  final MethodChannel _channel;

  /// Makes the PDF of [edition]. Throws a [PlatformException] if that fails.
  Future<PdfFile> make(Edition edition) async {
    final name = 'BCS-Daily-News-${edition.key}.pdf';
    final r = await _channel.invokeMapMethod<String, Object?>('make', {
      'name': name,
      'footer': S.pdfName(bnDate(edition.date), channelHandle),
      'warning': S.pdfFooter,
      'pageWord': S.pdfPage,
      'blocks': editionBlocks(edition),
    });
    return PdfFile(name: name, path: r!['path']! as String, pages: r['pages']! as int);
  }

  /// Opens it in the phone's PDF reader; false when there is none.
  Future<bool> open(PdfFile file) async => await _channel.invokeMethod<bool>('open', {'name': file.name}) ?? false;

  /// Lets the reader pick a folder; false when they went back.
  Future<bool> save(PdfFile file) async => await _channel.invokeMethod<bool>('save', {'name': file.name}) ?? false;
}

/// The page content of [e], top to bottom. The answers come after all the
/// questions, so the paper can be used to practise.
List<Block> editionBlocks(Edition e) {
  final out = <Block>[
    {
      'type': 'masthead',
      'day': bnDigits(e.date.day),
      'weekday': bnWeekday(e.date),
      'month': '${bnMonthYear(e.date)} · ${banglaDate(e.date)}',
      'brand': S.appLine,
      'line': S.counts(e.stories.length, e.mcqs.length),
      'after': 8,
    },
  ];
  for (final (i, s) in e.stories.indexed) {
    if (i > 0) out.add({'type': 'rule', 'before': 14, 'after': 4, 'keep': true});
    _story(out, s, i + 1);
  }
  if (e.mcqs.isNotEmpty) {
    out
      ..add(_newPart)
      ..add(_section(S.tabPractice));
    _questions(out, e.mcqs);
  }
  final weekly = e.weekly;
  if (weekly != null) {
    out
      ..add(_newPart)
      ..add(_section('${S.todayWeekly} · ${bnRange(weekly.from, weekly.to)}'));
    var explained = false;
    for (final (i, item) in weekly.items.indexed) {
      out.add({'type': 'text', 'style': 'question', 'text': item.headline, 'bubble': bnDigits(i + 1), 'before': 8, 'after': 2, 'keep': item.facts.isNotEmpty || item.gk.isNotEmpty});
      for (final f in item.facts) {
        out.add(_bullet(f, indent: 27, marks: true));
      }
      if (item.gk.isNotEmpty) {
        // What it is, in full the first time.
        out.add({'type': 'text', 'style': 'note', 'text': '${S.secGk}: ${explained ? S.noteGkShort : S.noteGk}', 'indent': 27, 'before': 3, 'after': 1, 'keep': true});
        explained = true;
        for (final g in item.gk) {
          out.add(_bullet(g, indent: 27));
        }
      }
    }
    if (weekly.mcqs.isNotEmpty) {
      out.add({..._section(S.weeklyQuiz), 'before': 16});
      _questions(out, weekly.mcqs);
    }
  }
  _answers(out, S.pdfAnswers, e.mcqs);
  if (weekly != null) _answers(out, S.pdfWeeklyAnswers, weekly.mcqs);
  out.add({'type': 'text', 'style': 'note', 'text': S.pdfLegal, 'before': 18});
  return out;
}

const Block _newPart = {'type': 'rule', 'double': true, 'before': 18, 'after': 6, 'keep': true};

Block _section(String text) => {'type': 'text', 'style': 'section', 'text': text, 'after': 6, 'keep': true};

Block _bullet(String text, {double indent = 0, bool marks = false}) => {
  'type': 'text',
  'style': 'body',
  'text': text,
  'bullet': true,
  'indent': indent,
  'after': 2,
  if (marks)
    'marks': [
      for (final s in figureSpans(text)) [s.start, s.end],
    ],
};

/// A story as the reader page has it, with the part for the written exam
/// open.
void _story(List<Block> out, Story s, int n) {
  void label(String text, [String? note]) => out.add({'type': 'text', 'style': 'label', 'text': text, 'note': ?note, 'before': 8, 'after': 2, 'keep': true});
  void body(String text) => out.add({'type': 'text', 'style': 'body', 'text': text});
  void list(Iterable<String> texts, {bool marks = false}) {
    for (final t in texts) {
      out.add(_bullet(t, marks: marks));
    }
  }

  Block small(String text) => {'type': 'text', 'style': 'note', 'text': text, 'indent': 27, 'before': 1, 'keep': true};
  Block source(String text, {double before = 1}) => {'type': 'text', 'style': 'note', 'text': text, 'before': before, 'tail': true};

  out
    ..add({'type': 'text', 'style': 'headline', 'text': s.headline, 'bubble': bnDigits(n), 'before': 8, 'after': 3, 'keep': true})
    ..add({
      'type': 'text',
      'style': 'meta',
      'text': [s.subjects.map((x) => x.name).join(', '), ?S.onlyFor(s.focus), s.published == null ? S.storyUndated : S.storyPublished(bnDayMonth(s.published!))].join(' · '),
      'indent': 27,
      'keep': true,
    });
  if (s.syllabus != null) out.add(small(S.storySyllabus(s.syllabus!)));
  if (s.excerptOnly) out.add(small(S.storyExcerptOnly));
  if (s.whatsNew != null) {
    label(S.secNew, S.noteAi);
    body(s.whatsNew!);
  }
  if (s.whatHappened.isNotEmpty) {
    label(S.secWhat, S.noteReport);
    body(s.whatHappened);
  }
  if (s.prelimsFacts.isNotEmpty) {
    label(S.secPrelims, S.noteReport);
    list([for (final f in s.prelimsFacts) f.text], marks: true);
  }
  if (s.gk.isNotEmpty) {
    label(S.secGk, S.noteGk);
    list(s.gk);
  }
  if (s.otherFacts.isNotEmpty) {
    label(s.prelimsFacts.isEmpty ? S.secFactsOnly : S.secFacts, S.noteReport);
    list([for (final f in s.otherFacts) f.text]);
  }
  if (s.likelyQuestion != null) {
    label(S.secQuestion, S.noteQuestion);
    body(s.likelyQuestion!);
  }
  if (s.writtenPoints.isNotEmpty) {
    label(S.secPoints, S.noteAi);
    list(s.writtenPoints);
  }
  if (s.background != null) {
    label(S.secBackground, S.noteBackground);
    body(s.background!);
  }
  if (s.claims.isNotEmpty) {
    label(S.secClaims, S.noteClaims);
    list([for (final c in s.claims) c.by.isEmpty ? c.text : '${c.by}: ${c.text}']);
  }
  if (s.whyItMatters != null) {
    label(S.secWhy, S.noteAi);
    body(s.whyItMatters!);
  }
  String links(List<SourceLink> all) => [for (final l in all) '${publisherOf(l.uri, l.name)} (${l.uri.host.replaceFirst('www.', '')})'].join(', ');
  if (s.sources.isNotEmpty) out.add(source('${S.secSources}: ${links(s.sources)}', before: 7));
  if (s.official.isNotEmpty) out.add(source('${S.secOfficial}: ${links(s.official)}'));
}

void _questions(List<Block> out, List<Mcq> questions) {
  out.add({'type': 'text', 'style': 'note', 'text': S.pdfAnswersNote, 'after': 2, 'keep': true});
  for (final (i, q) in questions.indexed) {
    out
      ..add({'type': 'text', 'style': 'question', 'text': q.question, 'bubble': bnDigits(i + 1), 'before': 8, 'after': 3, 'keep': true})
      ..add({'type': 'options', 'options': q.options, 'letters': optionLetters});
  }
}

void _answers(List<Block> out, String title, List<Mcq> questions) {
  if (questions.isEmpty) return;
  out.add({'type': 'text', 'style': 'label', 'text': title, 'before': 18, 'after': 3, 'keep': true});
  for (final (i, q) in questions.indexed) {
    final why = [?q.explanation, if (q.generalKnowledge) '(${S.quizFromGk})'].join(' ');
    out.add({'type': 'text', 'style': 'body', 'text': '(${optionLetters[q.answer]}) ${q.options[q.answer]}${why.isEmpty ? '' : ' — $why'}', 'bubble': bnDigits(i + 1), 'small': true, 'after': 5});
  }
}
