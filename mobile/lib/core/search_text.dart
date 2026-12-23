/// Text made comparable for the search: Bengali is typed and encoded in more
/// than one way, and a reader searches for "53" as well as "৫৩".
///
/// The phone keeps each story's text as this made it when the edition came
/// (Store.put): after a change of the rules, those have to be made anew.
library;

import 'figures.dart' show Span;

const _split = {
  // য়, ড়, ঢ়, র‍ and the two-part vowel signs, as letter and sign.
  0x09DF: [0x09AF, 0x09BC],
  0x09DC: [0x09A1, 0x09BC],
  0x09DD: [0x09A2, 0x09BC],
  0x09CB: [0x09C7, 0x09BE],
  0x09CC: [0x09C7, 0x09D7],
  // ৎ as ত্.
  0x09CE: [0x09A4, 0x09CD],
};

bool _isJoiner(int c) => c == 0x200C || c == 0x200D || c == 0x00AD || c == 0x0981 || c == 0x0983;

/// Letters that sound alike and are typed for one another: সরকারী, ভুমি, বানিজ্য.
const _alike = {0x09C0: 0x09BF, 0x09C2: 0x09C1, 0x09A3: 0x09A8};

bool _isWordPart(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x24F && c != 0xD7 && c != 0xF7) ||
    // The Bengali block; its danda signs (0964, 0965) lie outside.
    (c >= 0x0980 && c <= 0x09FF);

/// A text and, for each of its normalised characters, where in the original
/// that character came from.
class SearchText {
  SearchText._(this.text, this._from, this._end);

  final String text;
  final List<int> _from;

  /// Where the last word ends in the original.
  final int _end;

  factory SearchText(String original) {
    final out = StringBuffer();
    final from = <int>[];
    var space = true;
    void add(int c, int i) {
      out.writeCharCode(c);
      from.add(i);
      space = false;
    }

    for (var i = 0; i < original.length; i++) {
      var c = original.codeUnitAt(i);
      if (_isJoiner(c)) continue;
      if (c >= 0x41 && c <= 0x5A) c += 32;
      if (c >= 0x09E6 && c <= 0x09EF) c = 0x30 + c - 0x09E6;
      c = _alike[c] ?? c;
      // ঙ্ক, ঙ্গ as ংক, ংগ.
      if (c == 0x0999 && i + 1 < original.length && original.codeUnitAt(i + 1) == 0x09CD) {
        add(0x0982, i++);
        continue;
      }
      final parts = _split[c];
      if (parts != null) {
        for (final p in parts) {
          add(p, i);
        }
      } else if (_isWordPart(c)) {
        add(c, i);
      } else if (c == 0x2E && _betweenDigits(original, i)) {
        // 4.7 stays 4.7: as 47 it would find 1947.
        add(c, i);
      } else if (!space && !(c == 0x2C && _betweenDigits(original, i))) {
        add(0x20, i);
        space = true;
      }
    }
    var text = out.toString();
    var end = original.length;
    if (text.endsWith(' ')) {
      text = text.substring(0, text.length - 1);
      end = from.removeLast();
    }
    return SearchText._(text, from, end);
  }

  /// 46,019 is found as 46019.
  static bool _betweenDigits(String s, int i) => i > 0 && i + 1 < s.length && _isDigit(s.codeUnitAt(i - 1)) && _isDigit(s.codeUnitAt(i + 1));

  static bool _isDigit(int c) => (c >= 0x30 && c <= 0x39) || (c >= 0x09E6 && c <= 0x09EF);

  /// Where [words] (see [searchWords]) stand in the original text, merged and
  /// in order.
  List<Span> find(Iterable<String> words) {
    final hits = <Span>[], line = ' $text ';
    for (final w in words.expand((w) => w.split('|'))) {
      final length = w.trim().length, before = w.startsWith(' ') ? 1 : 0;
      if (length == 0) continue;
      for (var at = line.indexOf(w); at >= 0; at = line.indexOf(w, at + before + length)) {
        final first = at + before - 1, last = first + length;
        hits.add((start: _from[first], end: last < _from.length ? _from[last] : _end));
      }
    }
    hits.sort((a, b) => a.start.compareTo(b.start));
    final out = <Span>[];
    for (final h in hits) {
      if (out.isNotEmpty && h.start <= out.last.end) {
        if (h.end > out.last.end) out.last = (start: out.last.start, end: h.end);
      } else {
        out.add(h);
      }
    }
    return out;
  }
}

/// The words of a search, normalised; at most eight.
///
/// The papers write IMF and আইএমএফ, and whoever looks for one wants both: such
/// a word is all its spellings, with strokes between them. One in Latin
/// letters has a space before it, so that AI isn't found in Thai. One that
/// wasn't typed has a space behind it too: এআই doesn't mean Airport. So does
/// জি-২০, which is neither in এলপিজি ২০ nor in ফাইভ-জি ২০২৬.
List<String> searchWords(String query) {
  var rest = ' ${SearchText(query).text} ';
  final words = <String>[];
  String whole(String s) => _latin.hasMatch(s) || _numbered.hasMatch(s) ? ' $s ' : s;
  for (final names in _names) {
    for (final name in names) {
      if (!rest.contains(' $name ')) continue;
      words.add(names.map(whole).join('|'));
      rest = rest.replaceAll(' $name ', ' ');
    }
  }
  for (final w in rest.split(' ')) {
    if (w.isEmpty) continue;
    final other = _respelt(w);
    words.add([_latin.hasMatch(w) ? ' $w' : w, if (other != null) whole(other)].join('|'));
  }
  return words.take(8).toList();
}

final _latin = RegExp('^[a-z]');
final _numbered = RegExp(r' \d+$');

/// Names that are said as a word, or have another one in Bengali.
final _names = [
  for (final names in const [
    ['World Bank', 'বিশ্বব্যাংক', 'বিশ্ব ব্যাংক'],
    ['United Nations', 'UN', 'জাতিসংঘ'],
    ['UNICEF', 'ইউনিসেফ'],
    ['UNESCO', 'ইউনেস্কো', 'ইউনেসকো'],
    ['NATO', 'ন্যাটো'],
    ['SAARC', 'সার্ক'],
    ['ASEAN', 'আসিয়ান'],
    ['BIMSTEC', 'বিমসটেক'],
    ['BRICS', 'ব্রিকস'],
    ['OPEC', 'ওপেক'],
    ['NASA', 'নাসা'],
    ['ECNEC', 'একনেক'],
    ['RAJUK', 'রাজউক'],
    ['G20', 'G-20', 'জি২০', 'জি-২০'],
    ['G7', 'G-7', 'জি৭', 'জি-৭'],
    ['D8', 'D-8', 'ডি৮', 'ডি-৮'],
  ])
    [for (final name in names) SearchText(name).text],
  // The climate summits: 31 was in 2026.
  for (var n = 26; n < 60; n++) ['cop$n', 'cop $n', 'কপ$n', 'কপ $n'],
];

/// The names of the letters A to Z, as the papers write them.
final _letters = SearchText('এ বি সি ডি ই এফ জি এইচ আই জে কে এল এম এন ও পি কিউ আর এস টি ইউ ভি ডব্লিউ এক্স ওয়াই জেড').text.split(' ');

/// One of them, and not the beginning of something longer.
final _letter = RegExp('(?:${([..._letters]..sort((a, b) => b.length - a.length)).join('|')})(?![\u0981-\u0983\u09BC\u09BE-\u09CD\u09D7])');

/// [word] in the other script if it is said letter by letter, as IMF is.
String? _respelt(String word) {
  if (RegExp(r'^[a-z]{2,6}$').hasMatch(word)) return word.codeUnits.map((c) => _letters[c - 0x61]).join();
  final latin = StringBuffer();
  for (var at = 0; at < word.length;) {
    final letter = _letter.matchAsPrefix(word, at)?[0];
    if (letter == null) return null;
    latin.writeCharCode(0x61 + _letters.indexOf(letter));
    at += letter.length;
  }
  return latin.length < 2 ? null : latin.toString();
}
