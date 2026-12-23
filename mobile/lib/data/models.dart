/// The feed's data (feed/v1/, written by app/feed.py in the engine).
///
/// Everything here is untrusted text from news reports and an AI model: it is
/// parsed tolerantly (a damaged part is dropped, never the whole edition),
/// cleaned of control characters, capped in length, and only ever shown as
/// plain text. Links are kept only when they are well-formed http(s) URLs.
library;

import 'package:crypto/crypto.dart' show sha256;

import '../core/bn.dart';

/// The newest feed schema this app understands.
const feedSchema = 1;

const _maxText = 6000;

final _keyRx = RegExp(r'^\d{4}-\d{2}-\d{2}(?:-m(\d{1,3}))?$');
// C0/C1 controls (bar the line feed), bidi overrides and isolates, and other
// invisible characters that could disguise text. ZWJ and ZWNJ stay: Bengali
// spelling uses them.
final _unwanted = RegExp('[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u200E\u200F\u202A-\u202E\u2060-\u2069\uFEFF\uFFF9-\uFFFB]');

typedef Json = Map<String, Object?>;

// Half of a character: JSON may carry one, and drawing it throws.
final _halves = RegExp('[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]');

/// Nothing in [s] needs to be taken out, nor do two spaces in a [line]. Most
/// texts are like this, and one look at each letter takes a fiftieth of what
/// the expressions above do.
bool _isClean(String s, {bool line = false}) {
  var before = 0x20;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    final odd =
        c < 0x20 && (line || c != 0x0A) ||
        c >= 0x7F && c <= 0xA0 ||
        c == 0x1680 ||
        // The joiners, dashes and quotation marks are what remains of these.
        c >= 0x2000 && c <= 0x206F && c != 0x200C && c != 0x200D && (c < 0x2010 || c > 0x2027) ||
        c == 0x3000 ||
        c >= 0xD800;
    if (odd || (c == 0x20 || c == 0x0A) && (i == 0 || line && before == 0x20)) return false;
    before = c;
  }
  return before != 0x20 && before != 0x0A;
}

String _text(Object? v) {
  if (v is! String) return '';
  if (v.length <= _maxText && _isClean(v)) return v;
  final t = v.replaceAll(_unwanted, ' ').trim();
  return (t.length > _maxText ? '${t.substring(0, _maxText)}…' : t).replaceAll(_halves, '\uFFFD');
}

/// [v] as one line of plain text of at most [limit] letters; empty when it is
/// no text.
String cleanLine(Object? v, int limit) {
  if (v is String && v.length <= limit && _isClean(v, line: true)) return v;
  final t = _text(v).replaceAll(RegExp(r'\s+'), ' ');
  return t.length <= limit ? t : '${t.substring(0, limit).replaceAll(_halves, '').trimRight()}…';
}

String? _textOrNull(Object? v) {
  final t = _text(v);
  return t.isEmpty ? null : t;
}

List<String> _texts(Object? v) => [
  if (v is List)
    for (final x in v)
      if (_text(x).isNotEmpty) _text(x),
];

List<T> _list<T>(Object? v, T? Function(Json) parse) => [
  if (v is List)
    for (final x in v)
      if (x is Map) ?parse(x.cast<String, Object?>()),
];

/// True for an edition key: the day, or the day and `-m<n>` for an extra one.
bool isEditionKey(Object? key) => key is String && _keyRx.hasMatch(key) && parseDay(key.substring(0, 10)) != null;

/// 0 for the daily edition, n for the day's nth extra one.
int editionSeq(String key) => int.tryParse(_keyRx.firstMatch(key)?.group(1) ?? '') ?? 0;

class Subject {
  const Subject(this.id, this.name);

  final String id;
  final String name;

  static const other = Subject('', 'সাধারণ');

  static Subject? parse(Json j) {
    final name = _text(j['name']);
    return name.isEmpty ? null : Subject(_text(j['id']), name);
  }

  @override
  bool operator ==(Object other) => other is Subject && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// The syllabus subjects, in the engine's order (app/config.py SUBJECTS).
const subjects = [
  Subject('bangladesh_affairs', 'বাংলাদেশ বিষয়াবলি'),
  Subject('international_affairs', 'আন্তর্জাতিক বিষয়াবলি'),
  Subject('economy', 'অর্থনীতি'),
  Subject('environment_climate', 'পরিবেশ ও জলবায়ু'),
  Subject('science_technology', 'বিজ্ঞান ও প্রযুক্তি'),
  Subject('foreign_policy_geopolitics', 'পররাষ্ট্রনীতি ও ভূ-রাজনীতি'),
  Subject('constitution_governance', 'সংবিধান ও সুশাসন'),
  Subject('awards_reports_indices', 'পুরস্কার, প্রতিবেদন ও সূচক'),
];

/// A link out of the app: http(s) with a host, nothing else.
class SourceLink {
  const SourceLink(this.name, this.uri);

  final String name;
  final Uri uri;

  static SourceLink? parse(Object? v) {
    if (v is! Map) return null;
    final uri = webUri(v['url']);
    if (uri == null) return null;
    final name = _text(v['name']);
    return SourceLink(name.isEmpty ? uri.host : name, uri);
  }
}

/// [value] as an http(s) URI with a host and no user info, or null.
Uri? webUri(Object? value) {
  if (value is! String || value.length > 2048 || value.contains(_unwanted)) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http')) || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  return uri;
}

class Fact {
  const Fact(this.text, {required this.prelims});

  final String text;

  /// Worth remembering for the prelims, by the engine's judgement.
  final bool prelims;
}

class Claim {
  const Claim(this.by, this.text);

  final String by;
  final String text;
}

/// Which part of the exam a story is for.
enum Focus { prelims, written, both }

class Story {
  Story._(this.raw, this.id, this.n, this.headline, this.subjects, this.focus, this.whatHappened);

  /// As it came, for a saved copy that outlives the edition.
  final Json raw;
  final String id;
  final int n;
  final String headline;
  final List<Subject> subjects;

  final Focus focus;
  final String whatHappened;

  late final String? syllabus = _textOrNull(raw['syllabus']);
  late final DateTime? published = parseDay(raw['published']);
  late final bool excerptOnly = raw['excerpt_only'] == true;
  late final String? whatsNew = _textOrNull(raw['whats_new']);
  late final DateTime? followupOf = parseDay(raw['followup_of_date']);
  late final List<Fact> facts = _list(raw['facts'], (j) => _text(j['text']).isEmpty ? null : Fact(_text(j['text']), prelims: j['prelims'] == true));
  late final List<Claim> claims = _list(raw['claims'], (j) => _text(j['text']).isEmpty ? null : Claim(_text(j['by']), _text(j['text'])));
  late final String? whyItMatters = _textOrNull(raw['why_it_matters']);
  late final List<String> writtenPoints = _texts(raw['written_points']);
  late final List<String> gk = _texts(raw['gk']);
  late final String? background = _textOrNull(raw['background']);
  late final String? likelyQuestion = _textOrNull(raw['likely_question']);
  late final List<SourceLink> sources = _links(raw['sources']);

  /// Websites of bodies the story is about, but not the one it is from: that
  /// stands among the [sources].
  late final List<SourceLink> official = [
    for (final site in _links(raw['official']))
      if (!sources.any((s) => s.uri.host == site.uri.host)) site,
  ];

  Subject get subject => subjects.first;
  List<Fact> get prelimsFacts => [
    for (final f in facts)
      if (f.prelims) f,
  ];
  List<Fact> get otherFacts => [
    for (final f in facts)
      if (!f.prelims) f,
  ];

  /// What a prelims reader reads.
  Iterable<String> get mainTexts => [headline, ?whatsNew, whatHappened, for (final f in facts) f.text, ...gk];

  /// What is for the written exam.
  Iterable<String> get writtenTexts => [?likelyQuestion, ...writtenPoints, ?background, for (final c in claims) '${c.by} ${c.text}', ?whyItMatters];

  bool get hasWritten => writtenTexts.isNotEmpty;

  /// Every text of the story, for the search. Not the syllabus topic: its name
  /// is a list, and whoever looks for drugs doesn't want the report on hunger.
  Iterable<String> get texts => [...mainTexts, ...writtenTexts];

  static List<SourceLink> _links(Object? v) => [
    if (v is List)
      for (final x in v) ?SourceLink.parse(x),
  ];

  /// Null without an id or a headline, or with nothing to read.
  static Story? parse(Json j, {int position = 0}) {
    final id = _text(j['id']), headline = _text(j['headline']);
    final what = _text(j['what_happened']);
    if (id.isEmpty || id.length > 80 || headline.isEmpty) return null;
    if (what.isEmpty && (j['facts'] is! List || (j['facts']! as List).isEmpty)) return null;
    final parsed = _list(j['subjects'], Subject.parse);
    return Story._(
      j,
      id,
      j['n'] is int && (j['n']! as int) > 0 ? j['n']! as int : position + 1,
      headline,
      parsed.isEmpty ? const [Subject.other] : parsed,
      Focus.values.asNameMap()[j['focus']] ?? Focus.both,
      what,
    );
  }
}

class Mcq {
  const Mcq._({
    required this.raw,
    required this.id,
    required this.question,
    required this.options,
    required this.answer,
    required this.explanation,
    required this.subject,
    required this.generalKnowledge,
    required this.source,
    required this.storyId,
  });

  final Json raw;

  /// Made from the question and its options, in their order: it stays when a
  /// rewritten edition moves the question or corrects its answer, and the
  /// number of the option a reader chose always means the same one.
  final String id;
  final String question;
  final List<String> options;

  /// Index of the right option.
  final int answer;
  final String? explanation;
  final Subject subject;

  /// From the model's general knowledge, not from the report.
  final bool generalKnowledge;
  final SourceLink? source;
  final String? storyId;

  /// Null unless the question can be asked and marked: a question, 2 to 6
  /// distinct options, none empty, and an answer among them.
  static Mcq? parse(Json j) {
    final question = _text(j['question']);
    final options = j['options'] is List ? [for (final o in j['options']! as List) _text(o)] : const <String>[];
    final answer = j['answer'];
    if (question.isEmpty || options.length < 2 || options.length > 6 || options.any((o) => o.isEmpty)) return null;
    if (options.toSet().length != options.length) return null;
    if (answer is! int || answer < 0 || answer >= options.length) return null;
    return Mcq._(
      raw: j,
      id: stableId([question, ...options].join('\n')),
      question: question,
      options: List.unmodifiable(options),
      answer: answer,
      explanation: _textOrNull(j['explanation']),
      subject: (j['subject'] is Map ? Subject.parse((j['subject']! as Map).cast<String, Object?>()) : null) ?? Subject.other,
      generalKnowledge: j['basis'] == 'gk',
      source: SourceLink.parse(j['source']),
      storyId: _textOrNull(j['story_id']),
    );
  }
}

/// The mark of an edition's file, as the engine puts it in the index: the
/// first 16 hex digits of the SHA-256 of its bytes.
String fileHash(List<int> bytes) => sha256.convert(bytes).toString().substring(0, 16);

/// 64 bits of FNV-1a over the UTF-16 units, in hex: the same on every phone
/// and in every version of the app.
String stableId(String text) {
  var a = 0x811C9DC5, b = 0x01000193 ^ 0x5BD1E995;
  for (final u in text.codeUnits) {
    a = ((a ^ (u & 0xFF)) * 0x01000193) & 0xFFFFFFFF;
    a = ((a ^ (u >> 8)) * 0x01000193) & 0xFFFFFFFF;
    b = ((b ^ (u >> 8) ^ 0x9E) * 0x01000193) & 0xFFFFFFFF;
    b = ((b ^ (u & 0xFF)) * 0x01000193) & 0xFFFFFFFF;
  }
  return a.toRadixString(16).padLeft(8, '0') + b.toRadixString(16).padLeft(8, '0');
}

class WeeklyItem {
  const WeeklyItem({required this.headline, required this.date, required this.days, required this.subject, required this.facts, required this.gk, required this.source, this.storyId});

  final String headline;
  final DateTime? date;

  /// How many days of the week the story ran.
  final int days;
  final Subject subject;
  final List<String> facts;
  final List<String> gk;
  final SourceLink? source;

  /// The story in the edition that told it, if the phone has that.
  final String? storyId;

  static WeeklyItem? parse(Json j) {
    final headline = _text(j['headline']);
    final facts = _texts(j['facts']), gk = _texts(j['gk']);
    if (headline.isEmpty) return null;
    return WeeklyItem(
      headline: headline,
      date: parseDay(j['date']),
      days: j['days'] is int && (j['days']! as int) > 1 ? j['days']! as int : 1,
      subject: (j['subject'] is Map ? Subject.parse((j['subject']! as Map).cast<String, Object?>()) : null) ?? Subject.other,
      facts: facts,
      gk: gk,
      source: SourceLink.parse(j['source']),
      storyId: _textOrNull(j['story_id']),
    );
  }
}

/// At 150 words a minute, as the Telegram edition counts (app/render.py), and
/// half a minute for a question.
int _minutes(Iterable<String> texts, int questions) {
  final words = texts.fold(0, (n, t) => n + RegExp(r'\S+').allMatches(t).length);
  return (words / 150 + questions / 2).round().clamp(1, 99);
}

/// The Friday edition's revision of the week.
class Weekly {
  const Weekly({required this.from, required this.to, required this.items, required this.mcqs});

  final DateTime from;
  final DateTime to;
  final List<WeeklyItem> items;
  final List<Mcq> mcqs;

  int get minutes => _minutes([
    for (final i in items) ...[i.headline, ...i.facts, ...i.gk],
  ], mcqs.length);

  static Weekly? parse(Object? v) {
    if (v is! Map) return null;
    final j = v.cast<String, Object?>();
    final from = parseDay(j['from']), to = parseDay(j['to']);
    final items = _list(j['items'], WeeklyItem.parse);
    if (from == null || to == null || to.isBefore(from) || items.isEmpty) return null;
    return Weekly(from: from, to: to, items: items, mcqs: _questions(j['mcqs']));
  }
}

/// The questions of a list, each once.
List<Mcq> _questions(Object? v) {
  final seen = <String>{};
  return [
    for (final q in _list(v, Mcq.parse))
      if (seen.add(q.id)) q,
  ];
}

class Edition {
  Edition._({
    required this.key,
    required this.date,
    required this.extra,
    required this.stories,
    required this.mcqs,
    required this.weekly,
    required this.partial,
    required this.rev,
    required this.deliveredAt,
  });

  final String key;

  /// The edition's day in Bangladesh, as a UTC date.
  final DateTime date;

  /// An extra edition of the day ("-m1"), not the morning's.
  final bool extra;
  final List<Story> stories;
  final List<Mcq> mcqs;
  final Weekly? weekly;

  /// The engine couldn't make all of its stories.
  final bool partial;

  /// Counted up by one with each correction by hand.
  final int rev;
  final DateTime? deliveredAt;

  int get seq => editionSeq(key);

  /// Everything it asks, the week's questions too.
  Iterable<Mcq> get questions => [...mcqs, ...?weekly?.mcqs];

  /// Minutes for the stories and the questions, with or without the parts
  /// for the written exam.
  int minutes({required bool written}) => _minutes([
    for (final s in stories) ...[...s.mainTexts, if (written) ...s.writtenTexts],
  ], mcqs.length);

  Story? story(String id) => stories.where((s) => s.id == id).firstOrNull;

  /// Throws [FormatException] when [json] is not a readable edition, and
  /// [NewerSchemaException] when it needs a newer app. [expectedKey] guards
  /// against a file served under another edition's name.
  factory Edition.fromJson(Object? json, {String? expectedKey}) {
    if (json is! Map) throw const FormatException('not an object');
    final j = json.cast<String, Object?>();
    final schema = j['schema'];
    if (schema is int && schema > feedSchema) throw NewerSchemaException(schema);
    final key = j['key'];
    if (!isEditionKey(key)) throw const FormatException('no edition key');
    if (expectedKey != null && key != expectedKey) throw const FormatException('another edition');
    final k = key! as String;
    final seen = <String>{};
    var position = 0;
    final stories = [
      for (final s in _list(j['stories'], (x) => Story.parse(x, position: position++)))
        if (seen.add(s.id)) s,
    ];
    if (stories.isEmpty) throw const FormatException('no stories');
    return Edition._(
      key: k,
      // By its name, whatever the file says: two editions with one date and
      // number would take each other's place in the database.
      date: parseDay(k.substring(0, 10))!,
      extra: editionSeq(k) > 0 || j['kind'] == 'extra',
      stories: List.unmodifiable(stories),
      mcqs: List.unmodifiable(_questions(j['mcqs'])),
      weekly: Weekly.parse(j['weekly']),
      // That there are no questions is said where they would be.
      partial: _texts(j['partial_reasons']).any((t) => !t.contains('MCQ')),
      rev: switch (j['rev']) {
        final num n => n.toInt(),
        _ => 1,
      },
      deliveredAt: j['delivered_at'] is String ? DateTime.tryParse(j['delivered_at']! as String)?.toUtc() : null,
    );
  }
}

/// The feed needs a newer version of the app.
class NewerSchemaException implements Exception {
  const NewerSchemaException(this.schema);
  final int schema;
  @override
  String toString() => 'feed schema $schema is newer than $feedSchema';
}

/// One edition in the archive's index.
class IndexEntry {
  const IndexEntry({required this.key, required this.date, required this.stories, required this.mcqs, required this.weekly, required this.headlines, this.hash});

  final String key;
  final DateTime date;
  final int stories;
  final int mcqs;
  final bool weekly;
  final List<String> headlines;

  /// Of the edition's file, as [fileHash] makes it: a text on the phone with
  /// another hash is out of date.
  final String? hash;

  bool get extra => editionSeq(key) > 0;

  static final _hashRx = RegExp(r'^[0-9a-f]{16}$');

  static IndexEntry? parse(Json j) {
    final key = j['key'];
    if (!isEditionKey(key)) return null;
    int count(Object? v) => v is int && v > 0 ? v : 0;
    return IndexEntry(
      key: key! as String,
      date: parseDay((key as String).substring(0, 10))!,
      stories: count(j['stories']),
      mcqs: count(j['mcqs']),
      weekly: j['weekly'] == true,
      headlines: [
        if (j['headlines'] case final List<Object?> all)
          for (final h in all.take(3))
            if (cleanLine(h, 300) case final line when line.isNotEmpty) line,
      ],
      hash: _hashRx.hasMatch(_text(j['hash'])) ? _text(j['hash']) : null,
    );
  }
}

/// index.json: the archive, newest first.
class FeedIndex {
  const FeedIndex(this.entries, {this.updatedAt = '', this.app});

  final List<IndexEntry> entries;

  /// When the list last changed (UTC, 2026-12-22T02:00:40Z, so it sorts as
  /// text): of two hosts' lists the later one counts, whichever came first.
  final String updatedAt;

  /// What the owner tells installed apps (RemoteInfo); null for nothing.
  final Object? app;

  static final _timeRx = RegExp(r'^20\d\d-\d\d-\d\dT\d\d:\d\d:\d\dZ$');

  factory FeedIndex.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('not an object');
    final j = json.cast<String, Object?>();
    final schema = j['schema'];
    if (schema is int && schema > feedSchema) throw NewerSchemaException(schema);
    if (j['editions'] is! List) throw const FormatException('no editions');
    final seen = <String>{};
    final entries = [
      for (final e in _list(j['editions'], IndexEntry.parse))
        if (seen.add(e.key)) e,
    ]..sort((a, b) => compareEditions(b.key, a.key));
    if (entries.isEmpty) throw const FormatException('an empty list');
    final at = _text(j['updated_at']);
    return FeedIndex(entries, updatedAt: _timeRx.hasMatch(at) ? at : '', app: j['app']);
  }
}

/// Oldest first: by day, then the day's extra editions in turn.
int compareEditions(String a, String b) {
  final day = a.substring(0, 10).compareTo(b.substring(0, 10));
  return day != 0 ? day : editionSeq(a).compareTo(editionSeq(b));
}
