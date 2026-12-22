/// Bengali digits, dates and the Bangla calendar.
library;

const _digits = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];

const _weekdays = ['সোমবার', 'মঙ্গলবার', 'বুধবার', 'বৃহস্পতিবার', 'শুক্রবার', 'শনিবার', 'রবিবার'];
const _weekdaysShort = ['সোম', 'মঙ্গল', 'বুধ', 'বৃহ', 'শুক্র', 'শনি', 'রবি'];

const _months = [
  'জানুয়ারি', 'ফেব্রুয়ারি', 'মার্চ', 'এপ্রিল', 'মে', 'জুন',
  'জুলাই', 'আগস্ট', 'সেপ্টেম্বর', 'অক্টোবর', 'নভেম্বর', 'ডিসেম্বর', //
];

const _banglaMonths = [
  'বৈশাখ', 'জ্যৈষ্ঠ', 'আষাঢ়', 'শ্রাবণ', 'ভাদ্র', 'আশ্বিন',
  'কার্তিক', 'অগ্রহায়ণ', 'পৌষ', 'মাঘ', 'ফাল্গুন', 'চৈত্র', //
];

/// [value] with Bengali digits: `bnDigits(12)` is ১২, `bnDigits('1.5')` ১.৫.
String bnDigits(Object value) {
  final text = value.toString();
  final out = StringBuffer();
  for (final unit in text.codeUnits) {
    if (unit >= 0x30 && unit <= 0x39) {
      out.write(_digits[unit - 0x30]);
    } else {
      out.writeCharCode(unit);
    }
  }
  return out.toString();
}

/// A mark such as 1.5 or 2 without a trailing ".0": ১.৫, ২. A negative mark
/// gets a real minus sign.
String bnMark(double value) {
  final rounded = (value * 100).round() / 100;
  final text = rounded == rounded.roundToDouble() ? rounded.abs().toStringAsFixed(0) : _trimZeros(rounded.abs().toStringAsFixed(2));
  return '${rounded < 0 ? '−' : ''}${bnDigits(text)}';
}

String _trimZeros(String s) => s.replaceFirst(RegExp(r'0+$'), '');

String bnWeekday(DateTime d) => _weekdays[d.weekday - 1];
String bnWeekdayShort(DateTime d) => _weekdaysShort[d.weekday - 1];
String bnMonth(int month) => _months[month - 1];

/// ২২ ডিসেম্বর ২০২৬
String bnDate(DateTime d) => '${bnDigits(d.day)} ${bnMonth(d.month)} ${bnDigits(d.year)}';

/// ২২ ডিসেম্বর
String bnDayMonth(DateTime d) => '${bnDigits(d.day)} ${bnMonth(d.month)}';

/// ডিসেম্বর ২০২৬
String bnMonthYear(DateTime d) => '${bnMonth(d.month)} ${bnDigits(d.year)}';

/// ১২–১৮ ডিসেম্বর, or ২৮ নভেম্বর–৪ ডিসেম্বর across months.
String bnRange(DateTime from, DateTime to) =>
    from.year == to.year && from.month == to.month ? '${bnDigits(from.day)}–${bnDigits(to.day)} ${bnMonth(to.month)}' : '${bnDayMonth(from)}–${bnDayMonth(to)}';

/// সকাল ৮:০২ — the clock as Bangladesh says it.
String bnClock(DateTime t) {
  final h = t.hour;
  final part = h < 4
      ? 'রাত'
      : h < 6
      ? 'ভোর'
      : h < 12
      ? 'সকাল'
      : h < 15
      ? 'দুপুর'
      : h < 18
      ? 'বিকেল'
      : h < 20
      ? 'সন্ধ্যা'
      : 'রাত';
  final hour = h % 12 == 0 ? 12 : h % 12;
  return '$part ${bnDigits(hour)}:${bnDigits(t.minute.toString().padLeft(2, '0'))}';
}

/// The date in the Bangla calendar as Bangladesh has used it since 2019:
/// Boishakh to Ashwin have 31 days, Kartik to Magh and Choitro 30, Falgun 29
/// (30 in a Gregorian leap year), and Pohela Boishakh is 14 April. So the
/// national days keep their dates: 21 February is always 8 Falgun, 26 March
/// 12 Choitro and 16 December 1 Poush.
({int day, int month, int year}) banglaCalendar(DateTime date) {
  final d = DateTime.utc(date.year, date.month, date.day);
  final newYear = DateTime.utc(d.year, 4, 14);
  final started = !d.isBefore(newYear);
  final start = started ? newYear : DateTime.utc(d.year - 1, 4, 14);
  // Falgun of this Bangla year falls in the February after its start.
  final falgun = _isLeap(start.year + 1) ? 30 : 29;
  final lengths = [31, 31, 31, 31, 31, 31, 30, 30, 30, 30, falgun, 30];
  var left = d.difference(start).inDays;
  var month = 0;
  while (left >= lengths[month]) {
    left -= lengths[month];
    month++;
  }
  return (day: left + 1, month: month + 1, year: start.year - 593);
}

bool _isLeap(int y) => (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;

/// ৭ পৌষ ১৪৩৩
String banglaDate(DateTime date) {
  final b = banglaCalendar(date);
  return '${bnDigits(b.day)} ${_banglaMonths[b.month - 1]} ${bnDigits(b.year)}';
}

const _monthsOf = ['জানুয়ারির', 'ফেব্রুয়ারির', 'মার্চের', 'এপ্রিলের', 'মের', 'জুনের', 'জুলাইয়ের', 'আগস্টের', 'সেপ্টেম্বরের', 'অক্টোবরের', 'নভেম্বরের', 'ডিসেম্বরের'];

/// ২২ ডিসেম্বরের: "of 22 December", the ending joined on.
String bnDayMonthOf(DateTime d) => '${bnDigits(d.day)} ${_monthsOf[d.month - 1]}';

const dhakaOffset = Duration(hours: 6);

/// Bangladesh wall-clock time (UTC+6, no daylight saving) of [instant], as a
/// UTC DateTime whose fields read as Dhaka's clock.
DateTime toDhaka(DateTime instant) => instant.toUtc().add(dhakaOffset);

/// Whether the phone's own clock shows another time than Bangladesh's.
bool isAbroad(DateTime now) => now.toLocal().timeZoneOffset != dhakaOffset;

/// The reader's day as a UTC date. It runs from one edition to the next, so
/// from eight to eight on Dhaka's clock: who does the evening's quiz past
/// midnight, or at seven before the new edition comes, still did that day's.
DateTime readingDay(DateTime instant) {
  final d = toDhaka(instant).subtract(const Duration(hours: 8));
  return DateTime.utc(d.year, d.month, d.day);
}

/// yyyy-MM-dd
String isoDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// A yyyy-MM-dd day as a UTC date; null for anything else, also for a day
/// that doesn't exist (2026-02-30).
DateTime? parseDay(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final d = DateTime.utc(int.parse(value.substring(0, 4)), int.parse(value.substring(5, 7)), int.parse(value.substring(8, 10)));
  return isoDay(d) == value ? d : null;
}
