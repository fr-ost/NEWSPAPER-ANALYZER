"""Relative time in a note, named: "চলতি অর্থবছরে" becomes "২০২৬-২৭ অর্থবছরে",
"গত বছরের" "২০২৫ সালের", "আগামী ৫ জানুয়ারি" "২০২৭ সালের ৫ জানুয়ারি".

The model is told to write that way and often doesn't. Notes are learnt months
later, one by one, and a fact that says "this year" can go neither into the
quiz nor into Friday's revision. Everything is counted from the story's
publication in Bangladesh time. A note may count from something else, though:
"২০২৪ সালে … গত বছরের চেয়ে" means 2023, and early in January "গত বছরের একই
মাসের চেয়ে" is said of December. What isn't certain stays as it is.
"""

from __future__ import annotations

import re
import unicodedata
from datetime import date

from .util import dhaka_time, normalize_digits

_BN = "\u0980-\u09FF"
# Names that are not months: the Long March rockets, "মার্চ টু ঢাকা", and the
# 2024 July uprising's charter, declaration and movement.
MARCH = r"(?<!লং )(?<!লং-)মার্চ(?!েন্ট)(?!\s*টু(?![\u0980-\u09FF]))"
# After a day number it is the month again ("১৬ জুলাই শহীদ হন").
JULY = (
    r"(?:(?<=[০-৯\d]\s)|(?<=[০-৯\d]ই\s)|(?<=[০-৯\d](?:লা|রা|ঠা)\s))জুলাই"
    r"|জুলাই(?!\s*(?:জাতীয়\s*)?সনদ|\s*ঘোষণাপত্র|\s*চার্টার|\s*(?:গণ)?-?অভ্যুত্থান|\s*আন্দোলন|\s*বিপ্লব|\s*যোদ্ধা|\s*শহীদ|\s*স্মৃতি)"
)


def _nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text)


def _rx(pattern: str) -> re.Pattern:
    return re.compile(_nfc(pattern))


_MONTHS = [
    ("জানুয়ারি", r"জানুয়ার[িী]"), ("ফেব্রুয়ারি", r"ফেব্রুয়ার[িী]"), ("মার্চ", MARCH), ("এপ্রিল", "এপ্রিল"), ("মে", "মে"), ("জুন", "জুন"),
    ("জুলাই", JULY), ("আগস্ট", "আগস্ট|আগষ্ট"), ("সেপ্টেম্বর", "সেপ্টেম্বর"), ("অক্টোবর", "অক্টোবর"), ("নভেম্বর", "নভেম্বর"), ("ডিসেম্বর", "ডিসেম্বর"),
]
_MONTH = "|".join(pattern for _, pattern in _MONTHS)
_EACH_MONTH = [_rx(pattern) for _, pattern in _MONTHS]
_CASE = r"(?:য়ের|য়ে|তে|ের|ে|র)?(?:ই|ও)?"  # the case ending, and "only" or "too" after it
_WHICH = rf"(?<![{_BN}])(?:(?P<last>গত)|(?P<next>আগামী)|(?P<this>এই|এ)|চলতি|বর্তমান)\s+"
_END = rf"(?![{_BN}])"
_NOT_SOME = r"(?!\s+(?:(?:দুয়|তিন|চার|পাঁচ|ছয়|সাত|আট|নয়|দশ|কয়|খান)েক|দুই\s+(?:ধরে|আগে)|ধরে))"  # "গত মাস তিনেক": some three months
_NO_YEAR = r"(?!\s*,?\s*\(?\s*[০-৯0-9]{4})"  # not "আগামী ৪ জানুয়ারি ২০২৭", "চলতি অর্থবছরের (২০২৬-২৭)"

_FISCAL = _rx(rf"{_WHICH}(?P<rest>অর্থবছর{_CASE}){_END}{_NO_YEAR}")
_YEAR = _rx(rf"{_WHICH}বছর(?P<case>{_CASE}){_END}{_NOT_SOME}{_NO_YEAR}")
_THAT_MONTH = _rx(rf"{_WHICH}(?P<rest>মাস{_CASE}){_END}{_NOT_SOME}(?!\s*,?\s*\(?\s*(?:{_MONTH})){_NO_YEAR}")
_DAY = r"(?P<day>[০-৯0-9]{1,2})(?:ই|লা|রা|ঠা|শে)?\s+"
_NAMED_MONTH = _rx(rf"{_WHICH}(?P<rest>(?:{_DAY})?(?P<month>{_MONTH}){_CASE}){_END}{_NO_YEAR}")
_IN_YEAR = {_nfc(k): _nfc(v) for k, v in {
    "ে": "সালে", "ের": "সালের", "ই": "সালেই", "ও": "সালেও", "েই": "সালেই", "েও": "সালেও", "েরই": "সালেরই", "েরও": "সালেরও",
}.items()}
# "গত বছর অক্টোবরে", "এ বছর ১৫ ডিসেম্বর": a time of that year. "গত বছর থেকে": from the year, not in it; and
# in "এ বছর উষ্ণতম বছর হবে" the year itself is what is spoken of.
_MONTH_NEXT = _rx(rf"\s+(?:{_DAY})?(?:{_MONTH}){_CASE}{_END}")
_YEAR_ITSELF = _rx(
    rf"\s+(?:থেকে|পর্যন্ত|নাগাদ|জুড়ে|শেষে)(?:ই|ও)?(?![{_BN}])|\s+ছিল\s+[^।;,]*তম(?![{_BN}])"
    rf"|[^।;,]*(?<![{_BN}])(?:(?<![০-৯0-9]\s)বছর\s+(?:হ|ছিল)|বছর(?:ের|গুলোর)\s+(?:একটি|অন্যতম))|\s+আন্তর্জাতিক\s+[^।;,]*বর্ষ\s*(?:[।;,]|$)"
)

# A time may count from another than the day of publication: from one that stands beside it, or from the one just over.
_A_MONTH = [_rx(rf"(?<![{_BN}])(?:{pattern}){'' if name == 'মে' else _CASE}{_END}") for name, pattern in _MONTHS]
_A_YEAR = re.compile(r"(?<!\d)(?:1[5-9]|20)\d\d(?!\d)")
_A_FISCAL = re.compile(r"(?<!\d)20\d\d(?=\s*[-–—/]\s*(?:20)?\d\d(?!\d))")
_JUST_OVER = _rx(r"সদ্য|বিদায়ী")
_COMPARED = _rx(r"\s+(?:একই|চেয়ে|তুলনায়|[^।;,]{0,40}ছিল)")
_QUOTED = re.compile(r"“[^”]*”|‘[^’]*’|\"[^\"]*\"|'[^']*'")  # somebody's own words, or a name: they stay
_RANGE = _rx(rf"\s*[-–—]\s*(?P<to>{_MONTH})")
_UPRISING = _rx(r"অভ্যুত্থান|আন্দোলন|বিপ্লব|পতন|হাসিনা")  # in July and August 2024, still "last July" to some
_THIS_YEAR = _rx(rf"(?<![{_BN}])(?:চলতি|বর্তমান|এই|এ)\s+বছর{_CASE}{_END}")
_THIS_FISCAL = _rx(rf"(?<![{_BN}])(?:চলতি|বর্তমান|এই|এ)\s+অর্থবছর{_CASE}{_END}")
_SETTLED = 10  # days: until then "this year" may still be the old one
_HAJJ = _rx(rf"(?<![{_BN}])হজ(?!রত|ম)")  # "this year's" is next spring's, once people sign up for it

# In talk of the budget "this year" may be the fiscal year.
_BUDGET = _rx(r"অর্থবছর|বাজেট|রাজস্ব|এডিপি|এনবিআর|ভর্তুকি|সুদ|\bFY|\b(?:[Ff]iscal|[Bb]udget|[Rr]evenue)")
# Another country's fiscal year may begin in April or October.
_ABROAD = _rx(
    r"ভারত|পাকিস্তান|যুক্তরাষ্ট্র|মার্কিন|যুক্তরাজ্য|ব্রিট|জাপান|কানাড|অস্ট্রেলিয়|মিয়ানমার|নেপাল|শ্রীলঙ্ক|চীন|ইন্দোনেশিয়|থাইল্যান্ড|সিঙ্গাপুর|মিসর|ইরান"
)
# Bangladesh's too, from 2028: 2027-28 is to have nine months (decided in principle in December 2026).
_FISCAL_YEARS_MOVE = date(2028, 4, 1)
# What a fact's quote says when "last" counts from the day it was written ("over the last year" is twelve months).
_LAST_MONTH = _rx(rf"\blast month|(?<![{_BN}])গত মাস")
_LAST_YEAR = _rx(rf"(?<!the )(?<!past )\blast year|\b(?:previous year|year (?:ago|earlier|before))|(?<![{_BN}])(?:গত|আগের) বছর")
_TO_BN = str.maketrans("0123456789", "০১২৩৪৫৬৭৮৯")


def _shift(m: re.Match) -> int:
    return 1 if m.group("next") else -1 if m.group("last") else 0


def name_time(text: str, published_at: str | None, home: bool = False, quote: str = "") -> str:
    """``text`` with its relative years and months named. ``home``: a story
    about Bangladesh, whose fiscal year (July to June) is meant then.
    ``quote``: the article's words that a fact rests on."""
    now = dhaka_time(published_at)
    if not text or not now:
        return text
    before = after = _nfc(text)
    quote = _nfc(quote)
    begun = date(now.year - (now.month < 7), 7, 1)  # the fiscal year

    def places(rx: re.Pattern) -> list[tuple[int, int]]:
        return [(int(found.group()), found.start()) for found in rx.finditer(normalize_digits(after))]

    def months() -> list[tuple[int, int]]:
        return [(n, found.start()) for n, rx in enumerate(_A_MONTH, 1) for found in rx.finditer(after)]

    def quoted(m: re.Match) -> bool:
        return any(q.start() < m.start() < q.end() for q in _QUOTED.finditer(after))

    def doubtful(m: re.Match, others: list[int], present: bool, days: int) -> bool:
        """Whether ``m`` may count from another time than today's. ``others``:
        where such times stand; ``present``: the text names today's too, which
        began ``days`` days ago."""
        if quoted(m):
            return True
        if m.group("last"):
            # In its first months the news is still of the old year, and compares it with the one before.
            return bool(others or _JUST_OVER.search(after) or (days <= 90 and not present and _COMPARED.match(after, m.end())))
        if m.group("next"):
            return days <= 1  # what comes out just after midnight was written the day before
        return days <= _SETTLED or bool(m.group("this") and any(at < m.start() for at in others))

    def named_month(m: re.Match) -> str:
        day = int(normalize_digits(m.group("day") or "0"))
        month = next(n for n, rx in enumerate(_EACH_MONTH, 1) if rx.match(after, m.start("month")))
        there, here = (month, day or now.day), (now.month, now.day)
        if not _shift(m) or quoted(m) or day > 31 or (month == now.month and not day) or (m.group("last") and there == here):
            return m.group(0)  # "last December" in December: which one?
        if month in (7, 8) and ((day, month) == (5, 8) or _UPRISING.search(after)):
            return m.group(0)
        to = _RANGE.match(after, m.end())
        if to and next(n for n, rx in enumerate(_EACH_MONTH, 1) if rx.match(after, to.start("to"))) < month:
            return m.group(0)  # "গত ডিসেম্বর-জানুয়ারিতে": in two years
        shift = -1 if m.group("last") and there > here else 1 if m.group("next") and there < here else 0
        return f"{_bn(now.year + shift)} সালের {m.group('rest')}"

    def that_month(m: re.Match) -> str:
        found = months()
        if doubtful(m, [at for n, at in found if n != now.month], any(n == now.month for n, _ in found), now.day):
            return m.group(0)
        if m.group("last") and quote and not _LAST_MONTH.search(quote):
            return m.group(0)
        n = now.year * 12 + now.month - 1 + _shift(m)
        return f"{_bn(n // 12)} সালের {_nfc(_MONTHS[n % 12][0])} {m.group('rest')}"

    def year(m: re.Match) -> str:
        named, in_it, years = now.year + _shift(m), _MONTH_NEXT.match(after, m.end()), places(_A_YEAR)
        days = now.timetuple().tm_yday
        others = [at for y, at in years if y != now.year]
        found = [(n, at) for n, at in months() if not (in_it and m.end() <= at < in_it.end())]
        if m.group("last"):
            others += [at for n, at in found if n > now.month]  # in January "December" is the old year's
        present = any(y == now.year for y, _ in years) or any(n <= now.month for n, _ in found) or (days > _SETTLED and bool(_THIS_YEAR.search(after)))
        if _BUDGET.search(f"{after} {quote}") or _HAJJ.search(after) or doubtful(m, others, present, days):
            return m.group(0)
        if m.group("last") and quote and not (_LAST_YEAR.search(quote) or str(named) in normalize_digits(quote)):
            return m.group(0)
        if m.group("case"):
            word = _IN_YEAR.get(m.group("case"))
        else:
            word = _nfc("সালের" if in_it else "সাল" if _YEAR_ITSELF.match(after, m.end()) else "সালে")
        return f"{_bn(named)} {word}" if word else m.group(0)

    def fiscal(m: re.Match) -> str:
        years, days = places(_A_FISCAL), (now.date() - begun).days + 1
        present = any(y == begun.year for y, _ in years) or (days > _SETTLED and bool(_THIS_FISCAL.search(after)))
        if doubtful(m, [at for y, at in years if y != begun.year], present, days):
            return m.group(0)
        start = begun.year + _shift(m)
        return f"{_bn(start)}-{_bn(f'{(start + 1) % 100:02d}')} {m.group('rest')}"

    for rx, named in ((_NAMED_MONTH, named_month), (_THAT_MONTH, that_month), (_YEAR, year)):
        after = rx.sub(named, after)
    if (home or _nfc("বাংলাদেশ") in after) and now.date() < _FISCAL_YEARS_MOVE and not _ABROAD.search(after):
        after = _FISCAL.sub(fiscal, after)
    return after if after != before else text


def _bn(number: int | str) -> str:
    return str(number).translate(_TO_BN)
