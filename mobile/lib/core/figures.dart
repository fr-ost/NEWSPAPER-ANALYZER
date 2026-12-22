/// Finds the figures in a fact (amounts with their unit, percentages, dates),
/// which the app marks with a highlighter: numbers are what the eye loses in a
/// line.
library;

/// A stretch of a text from [start] to [end].
typedef Span = ({int start, int end});

/// [text] with no-break spaces inside each of [spans], so that an amount and
/// its unit stay on one line; in one too long for that, each number and its
/// word. It keeps its length, so the spans still fit.
String unbroken(String text, List<Span> spans) {
  final out = StringBuffer();
  var at = 0;
  for (final s in spans) {
    final figure = text.substring(s.start, s.end);
    out
      ..write(text.substring(at, s.start))
      ..write(figure.length <= 22 ? figure.replaceAll(' ', '\u00A0') : figure.replaceAllMapped(_number, (m) => '${m[1]}\u00A0'));
    at = s.end;
  }
  out.write(text.substring(at));
  return out.toString();
}

// The feed's text may spell য়, ড় and ঢ় as one code point or as a letter
// and a nukta.
const _y = '(?:\u09DF|\u09AF\u09BC)';
const _r = '(?:\u09DC|\u09A1\u09BC)';
const _digit = '[0-9\u09E6-\u09EF]';
const _bn = '[\u0980-\u09E5\u200C\u200D]';
const _sp = '[ \u00A0]';

/// What belongs to the word after it: ১ in "১ লাখ ২৭ হাজার কোটি টাকা".
final _number = RegExp('($_digit|দশমিক|সা$_rে|সো$_yা|পৌনে) ');
// 4.7 · 46,019 · 2026–27 · 1/3 · ৯২ দশমিক ২
const _num = '$_digit+(?:[.,:/\u2013-]$_digit+)*(?:$_sp\u09A6\u09B6\u09AE\u09BF\u0995$_sp$_digit+)?';
const _scale = '(?:হাজার|লাখ|লক্ষ|কোটি|মিলি$_yন|বিলি$_yন|ট্রিলি$_yন)';
// মেয়ে is a girl, জুলাইয়ে "in July".
const _month = '(?:জানু$_yারি|ফেব্রু$_yারি|মার্চ|এপ্রিল|মে|জুন|জুলাই(?:$_yে)?|আগস্ট|সেপ্টেম্বর|অক্টোবর|নভেম্বর|ডিসেম্বর)';
const _monthEnd = '(?:$_yের|ের|র|$_y|ে|তে)?[ওই]?(?!$_bn)';
const _unit =
    '(?:শতাংশ|বেসিস প$_yেন্ট|টাকা(?:$_sp$_num$_spপ$_yসা)?|প$_yসা|মার্কিন ডলার|ডলার|ইউরো|পাউন্ড|রুপি|ই$_yেন|ইউ$_yান'
    '|বর্গকিলোমিটার|বর্গমিটার|কিলোমিটার|কিমি|মিটার|ফুট|হেক্টর|একর|মেগাও$_yাট|গিগাও$_yাট|মেট্রিক টন|টন|কেজি|মাইক্রোগ্রাম|লিটার|ব্যারেল|ডিগ্রি(?: সেলসি$_yাস)?'
    '|গুণ|বছর|মাস|সপ্তাহ|দিন|ঘণ্টা|মিনিট|জন|দেশ|আসন|মানুষ|শিশু|যাত্রী|পরিবার)';

final _figure = RegExp(
  // Not inside a Latin name or code: G20, F-16, COVID-19; nor a Bengali one: বিজি-৩৮৬.
  '(?<![A-Za-z0-9\u0980-\u09EF][-\u2013/.]?)'
  '(?:'
  // ২০২৯ সালের ২৪ নভেম্বর · ১ জানুয়ারি · ২৮ ফেব্রুয়ারি ২০২৭ · ৭–১০ অক্টোবর · ৭ই মার্চ
  '(?<date>(?:$_digit{4}$_spসালের$_sp)?$_digit{1,2}(?:[-\u2013]$_digit{1,2})?(?:ই|শে|লা|রা|ঠা)?$_sp$_month(?:$_sp$_digit{4}(?!$_digit))?$_monthEnd)'
  '|'
  // ২০২৬ সালের নভেম্বরে · ২০২৬ সালের জুলাই-নভেম্বর · ডিসেম্বর ২০২৬
  '$_digit{4}$_spসালের$_sp$_month(?:[-\u2013]$_month)?$_monthEnd'
  '|'
  '$_month$_sp$_digit{4}(?!$_digit)(?!$_bn)'
  '|'
  // ৭টা ৩২ মিনিটে · ২ ঘণ্টা ৩০ মিনিট
  '(?<time>$_digit{1,2}(?:টা|$_spঘণ্টা)$_sp$_digit{1,2}$_spমিনিট$_bn{0,3}(?!$_bn))'
  '|'
  // সাড়ে ১২ লাখ কোটি টাকা · ৪ হাজার ৫৯৭ কোটি ২৯ লাখ ৮৫ হাজার ৬০০ টাকা
  '(?:(?:সা$_rে|সো$_yা|পৌনে)$_sp)?$_num(?:%|$_bn+)?'
  '(?:[ \u00A0-]$_scale(?!$_bn)(?:$_sp$_scale(?!$_bn))?$_sp$_num(?!$_digit)$_bn{0,2}(?!$_bn))*'
  '(?<scale>(?:[ \u00A0-]$_scale){1,2}$_bn{0,3}(?!$_bn))?'
  '(?<unit>$_sp$_unit$_bn{0,3}(?!$_bn))?'
  ')',
);

final _latin = RegExp('[A-Za-z]');

/// What may stand between the two ends of a range.
final _to = RegExp('^(?:$_sp(?:থেকে|হতে|বা|ও)$_sp|[-\u2013])\$');

/// A lone one-digit number with nothing written onto it is not a figure, but
/// for the 1 in "1 to 3.3 per cent". A fact with more than five figures (a
/// list of law sections, a run of years) keeps only those with a unit or a day.
List<Span> figureSpans(String text) {
  final all = <(Span, bool)>[];
  var figures = 0;
  Span? digit;
  for (final m in _figure.allMatches(text)) {
    final s = m.group(0)!, span = (start: m.start, end: m.end), before = digit;
    digit = null;
    if (m.end < text.length && _latin.hasMatch(text[m.end])) continue; // 5G, 3D
    if (s.length == 1) {
      digit = span;
      continue;
    }
    final strong = ['date', 'time', 'scale', 'unit'].any((g) => m.namedGroup(g) != null) || s.endsWith('%');
    if (strong && before != null && _to.hasMatch(text.substring(before.end, m.start))) all.add((before, true));
    all.add((span, strong));
    figures++;
  }
  return [
    for (final (span, strong) in all)
      if (figures <= 5 || strong) span,
  ];
}
