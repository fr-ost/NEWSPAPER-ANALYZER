"""Relative time in a note, named: "চলতি অর্থবছরে" becomes "২০২৬-২৭ অর্থবছরে",
"গত বছরের" "২০২৫ সালের", "আগামী ৫ জানুয়ারি" "২০২৭ সালের ৫ জানুয়ারি".

The model is told to write that way and often doesn't. Notes are learnt months
later, one by one, and a fact that says "this year" can go neither into the
quiz nor into Friday's revision. Everything is counted from the story's
publication in Bangladesh time; what isn't certain stays as it is.
"""

from __future__ import annotations

import re
import unicodedata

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
_WHICH = rf"(?<![{_BN}])(?:(?P<last>গত|বিগত)|(?P<next>আগামী)|চলতি|বর্তমান|এই|এ)\s+"
_END = rf"(?![{_BN}])"
_NO_YEAR = r"(?!\s*,?\s*\(?\s*[০-৯0-9]{4})"  # not "আগামী ৪ জানুয়ারি ২০২৭", "চলতি অর্থবছরের (২০২৬-২৭)"

_FISCAL = _rx(rf"{_WHICH}(?P<rest>অর্থবছর{_CASE}){_END}{_NO_YEAR}")
_YEAR = _rx(rf"{_WHICH}বছর(?P<case>{_CASE}){_END}{_NO_YEAR}")
_THAT_MONTH = _rx(rf"{_WHICH}(?P<rest>মাস{_CASE}){_END}(?!\s*,?\s*\(?\s*(?:{_MONTH})){_NO_YEAR}")
_DAY = r"(?P<day>[০-৯0-9]{1,2})(?:ই|লা|রা|ঠা|শে)?\s+"
_NAMED_MONTH = _rx(rf"{_WHICH}(?P<rest>(?:{_DAY})?(?P<month>{_MONTH}){_CASE}){_END}{_NO_YEAR}")
_IN_YEAR = {_nfc(k): _nfc(v) for k, v in {
    "ে": "সালে", "ের": "সালের", "ই": "সালেই", "ও": "সালেও", "েই": "সালেই", "েও": "সালেও", "েরই": "সালেরই", "েরও": "সালেরও",
}.items()}
# "গত বছর অক্টোবরে": October of that year. "গত বছর থেকে": from the year, not in it; and in
# "এ বছর উষ্ণতম বছর হবে" the year itself is what is spoken of.
_MONTH_NEXT = _rx(rf"\s+(?:{_MONTH})")
_YEAR_ITSELF = _rx(rf"\s+(?:থেকে|পর্যন্ত|নাগাদ|ধরে|জুড়ে|শেষে)(?![{_BN}])|[^।;]*(?<![{_BN}])বছর\s+(?:হ|ছিল)")
# In talk of the budget "this year" may be the fiscal year.
_BUDGET = _rx(r"অর্থবছর|বাজেট|রাজস্ব|এডিপি|এনবিআর|ভর্তুকি|সুদ")
# Another country's fiscal year may begin in April or October.
_ABROAD = _rx(
    r"ভারত|পাকিস্তান|যুক্তরাষ্ট্র|মার্কিন|যুক্তরাজ্য|ব্রিট|জাপান|কানাড|অস্ট্রেলিয়|মিয়ানমার|নেপাল|শ্রীলঙ্ক|চীন|ইন্দোনেশিয়|থাইল্যান্ড|সিঙ্গাপুর|মিসর|ইরান"
)
_TO_BN = str.maketrans("0123456789", "০১২৩৪৫৬৭৮৯")


def _shift(m: re.Match) -> int:
    return 1 if m.group("next") else -1 if m.group("last") else 0


def name_time(text: str, published_at: str | None, home: bool = False) -> str:
    """``text`` with its relative years and months named. ``home``: a story
    about Bangladesh, whose fiscal year (July to June) is meant then."""
    now = dhaka_time(published_at)
    if not text or not now:
        return text
    before = after = _nfc(text)

    def year(m: re.Match) -> str:
        named, rest = now.year + _shift(m), after[m.end():]
        # Beside its own number "last year" may be the one before it.
        if _BUDGET.search(after) or (m.group("last") and str(named) in normalize_digits(after)):
            return m.group(0)
        if m.group("case"):
            word = _IN_YEAR.get(m.group("case"))
        else:
            word = _nfc("সালের" if _MONTH_NEXT.match(rest) else "সাল" if _YEAR_ITSELF.match(rest) else "সালে")
        return f"{_bn(named)} {word}" if word else m.group(0)

    def that_month(m: re.Match) -> str:
        n = now.year * 12 + now.month - 1 + _shift(m)
        return f"{_bn(n // 12)} সালের {_nfc(_MONTHS[n % 12][0])} {m.group('rest')}"

    def named_month(m: re.Match) -> str:
        day = int(normalize_digits(m.group("day") or "0"))
        month = next(n for n, rx in enumerate(_EACH_MONTH, 1) if rx.match(after, m.start("month")))
        if not _shift(m) or (month == now.month and not day):
            return m.group(0)  # "last December" in December: which one?
        there, here = (month, day or now.day), (now.month, now.day)
        shift = -1 if m.group("last") and there > here else 1 if m.group("next") and there < here else 0
        return f"{_bn(now.year + shift)} সালের {m.group('rest')}"

    def fiscal(m: re.Match) -> str:
        start = now.year - (now.month < 7) + _shift(m)
        return f"{_bn(start)}-{_bn(f'{(start + 1) % 100:02d}')} {m.group('rest')}"

    for rx, named in ((_NAMED_MONTH, named_month), (_THAT_MONTH, that_month), (_YEAR, year)):
        after = rx.sub(named, after)
    if (home or _nfc("বাংলাদেশ") in after) and not _ABROAD.search(after):
        after = _FISCAL.sub(fiscal, after)
    return after if after != before else text


def _bn(number: int | str) -> str:
    return str(number).translate(_TO_BN)
