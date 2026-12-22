"""Small shared helpers: time, hashing, URL and text normalisation."""

from __future__ import annotations

import hashlib
import re
import unicodedata
from datetime import datetime, timedelta, timezone
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

try:
    from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
except ImportError:  # pragma: no cover
    ZoneInfo = None  # type: ignore[assignment]
    ZoneInfoNotFoundError = Exception  # type: ignore[assignment,misc]

# Bangladesh has no DST, so a fixed offset is a safe fallback when the tz
# database is unavailable (e.g. minimal Windows Python installs).
_DHAKA_FALLBACK = timezone(timedelta(hours=6), "Asia/Dhaka")

_TRACKING_PARAMS = re.compile(r"^(utm_[a-z]+|fbclid|gclid|mc_cid|mc_eid|ref|ref_src|igshid|_ga|cmpid|s_cid)$", re.I)
_BENGALI_DIGITS = str.maketrans("০১২৩৪৫৬৭৮৯", "0123456789")
_WORD_RE = re.compile(r"[\wঀ-৿]+", re.UNICODE)
_NUMBER_RE = re.compile(r"\d+(?:[.,]\d+)*")


def get_tz(name: str):
    if ZoneInfo is not None:
        try:
            return ZoneInfo(name)
        except ZoneInfoNotFoundError:
            pass
    if name == "Asia/Dhaka":
        return _DHAKA_FALLBACK
    return timezone.utc


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def iso(dt: datetime | None) -> str | None:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc).isoformat(timespec="seconds")


def parse_iso(value: str | None) -> datetime | None:
    if not value or not isinstance(value, str):
        return None
    try:
        dt = datetime.fromisoformat(value)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt


def dhaka_time(value: str | None) -> datetime | None:
    """An ISO timestamp in Bangladesh time, where stories are dated as their
    readers see them (00:30 on 1 January in Dhaka is still 31 December in UTC)."""
    dt = parse_iso(value)
    return dt.astimezone(_DHAKA_FALLBACK) if dt else None


def sha256(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def short_hash(text: str, length: int = 16) -> str:
    return sha256(text)[:length]


def is_valid_http_url(url: str | None) -> bool:
    if not url or not isinstance(url, str) or len(url) > 2048:
        return False
    try:
        parts = urlsplit(url.strip())
    except ValueError:
        return False
    return parts.scheme in ("http", "https") and bool(parts.netloc) and " " not in parts.netloc


def canonicalize_url(url: str) -> str:
    """Conservative URL normalisation.

    Lower-cases scheme and host, upgrades http to https, drops fragments,
    ``www.`` prefixes, trailing slashes and well-known tracking parameters.
    Meaningful query parameters (e.g. article ids) are kept and sorted.
    """
    parts = urlsplit(url.strip())
    scheme = "https" if parts.scheme.lower() in ("http", "https") else parts.scheme.lower()
    host = (parts.hostname or "").lower()
    if host.startswith("www."):
        host = host[4:]
    netloc = host
    if parts.port and parts.port not in (80, 443):
        netloc = f"{host}:{parts.port}"
    path = re.sub(r"/{2,}", "/", parts.path or "/")
    if len(path) > 1:
        path = path.rstrip("/")
    query = [(k, v) for k, v in parse_qsl(parts.query, keep_blank_values=False) if not _TRACKING_PARAMS.match(k)]
    query.sort()
    return urlunsplit((scheme, netloc, path, urlencode(query), ""))


def normalize_digits(text: str) -> str:
    return text.translate(_BENGALI_DIGITS)


def normalize_text(text: str) -> str:
    """Lower-case, NFC-normalise, unify digits and collapse whitespace."""
    text = unicodedata.normalize("NFC", text or "")
    text = normalize_digits(text).lower()
    return re.sub(r"\s+", " ", text).strip()


def tokens(text: str) -> list[str]:
    return _WORD_RE.findall(normalize_text(text))


def one_of(value: object, allowed) -> bool:
    """``value in allowed`` for untrusted model output (a list or dict would
    otherwise raise TypeError against a set or dict)."""
    return isinstance(value, str) and value in allowed


# The look-behind keeps a decimal intact: '১৮.৫৬ লাখ কোটি' is 18.56 (lakh crore),
# not '18.' followed by 56 lakh = 5600000.
# The English words fold too, so "৮ লাখ টাকা" grounds against "Tk 8 lakh".
_LAKH_WORD = r"(?:লাখ|lakhs?(?![A-Za-z])|lacs?(?![A-Za-z]))"
_THOUSAND_WORD = r"(?:হাজার|thousand(?![A-Za-z]))"
_BN_LAKH_THOUSAND = re.compile(
    rf"(?<![\d.,])(\d+)\s*{_LAKH_WORD}\s*(\d+)\s*{_THOUSAND_WORD}(?:\s*(\d+)(?![\d.,]))?", re.I
)
_BN_LAKH = re.compile(rf"(?<![\d.,])(\d+)\s*{_LAKH_WORD}(?:\s*(\d+)(?![\d.,]))?", re.I)
_BN_THOUSAND = re.compile(rf"(?<![\d.,])(\d+)\s*{_THOUSAND_WORD}(?:\s*(\d+)(?![\d.,]))?", re.I)
_BN_DECIMAL = re.compile(r"(\d+|শূন্য)\s*দশমিক\s*(\d+)")  # papers write 0.3 as "শূন্য দশমিক ৩"


def fold_number_words(text: str) -> str:
    """Place-value words to digits: '৪১ হাজার ৮৭৯' -> '41879', '১ লাখ ৩৪
    হাজার ৩৯৬' -> '134396', '৩৩৯ দশমিক ১' -> '339.1', 'Tk 8 lakh' -> 'Tk
    800000', so the same figure written either way compares equal."""
    text = normalize_digits(text or "")
    text = _BN_DECIMAL.sub(lambda m: f"{m.group(1).replace('শূন্য', '0')}.{m.group(2)}", text)
    text = _BN_LAKH_THOUSAND.sub(lambda m: str(int(m.group(1)) * 100_000 + int(m.group(2)) * 1000 + int(m.group(3) or 0)), text)
    text = _BN_LAKH.sub(lambda m: str(int(m.group(1)) * 100_000 + int(m.group(2) or 0)), text)
    text = _BN_THOUSAND.sub(lambda m: str(int(m.group(1)) * 1000 + int(m.group(2) or 0)), text)
    return text


def extract_numbers(text: str) -> set[str]:
    """Numbers in ``text`` with separators removed (``1,250.5`` -> ``1250.5``;
    Bengali place-value words folded first, see ``fold_number_words``)."""
    found = set()
    for raw in _NUMBER_RE.findall(fold_number_words(text or "")):
        # Treat commas as thousands separators; keep decimal points.
        cleaned = raw.replace(",", "")
        cleaned = cleaned.rstrip(".")
        if cleaned:
            found.add(cleaned)
    return found


# Small numbers as papers write them, in words: English ones nearly always ("a
# seven-member committee", "Six more children die"), Bengali ones often ("সাত
# সদস্যের কমিটি"). A note may give them in digits.
_EN_ONES = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
_EN_RANKS = (
    "first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth thirteenth fourteenth fifteenth sixteenth "
    "seventeenth eighteenth nineteenth twentieth").split()
_EN_TENS = "twenty thirty forty fifty sixty seventy eighty ninety".split()
_EN_VALUE = {w: n for words in (_EN_ONES, _EN_RANKS) for n, w in enumerate(words, 1)} | {w: 10 * n for n, w in enumerate(_EN_TENS, 2)}
_EN_WORDED = re.compile(
    rf"(?<![A-Za-z])(?:({'|'.join(_EN_TENS)})[ -]({'|'.join(_EN_ONES[:9] + _EN_RANKS[:9])})|({'|'.join(_EN_VALUE)}))(?![A-Za-z])", re.I)
_EN_MANY = re.compile(r"(?:(?<![\d.,])(\d{1,2})|(?<![A-Za-z])an?)[ -](hundred|dozen)(?![A-Za-z])", re.I)

_BN_ONES = "এক দুই তিন চার পাঁচ ছয় সাত আট নয় দশ এগারো বারো তেরো চৌদ্দ পনেরো ষোলো সতেরো আঠারো উনিশ".split()
_BN_RANKS = "প্রথম দ্বিতীয় তৃতীয় চতুর্থ পঞ্চম ষষ্ঠ সপ্তম অষ্টম নবম দশম একাদশ দ্বাদশ ত্রয়োদশ চতুর্দশ পঞ্চদশ ষোড়শ সপ্তদশ অষ্টাদশ".split()
_BN_TENS = "বিশ ত্রিশ চল্লিশ পঞ্চাশ ষাট সত্তর আশি নব্বই".split()
_BN_VALUE = {
    unicodedata.normalize("NFC", w): n for words in (_BN_ONES, _BN_RANKS) for n, w in enumerate(words, 1)
} | {w: 10 * n for n, w in enumerate(_BN_TENS, 2)} | {"দু": 2}
# The word alone or with what it counts joined to it ("পাঁচটি", "দুজনের"), not
# the start of another ("তিনি", "আটক", "একই", "বিশেষ"). "নয়" is also "is not",
# and "দু" never stands alone.
_BN_COUNTED = "টি|টা|টো|জন|দিন|মাস|বছর|বার|দফা|দেশ|গুণ|দলীয়"
_BN_WORDED = re.compile(unicodedata.normalize(
    "NFC",
    rf"(?<![\u0980-\u09FF])(?!দু(?!{_BN_COUNTED}))(?!নয়(?!{_BN_COUNTED}|\s(?:{_BN_COUNTED}|সদস্য|ঘণ্টা|শতাংশ|হাজার|লাখ|কোটি)))"
    rf"({'|'.join(sorted(_BN_VALUE, key=len, reverse=True))})((?:(?:{_BN_COUNTED})(?:র|ের|য়|ে|তে|কে|ই|ও)?)?)(?![\u0980-\u09FF])"))


def words_to_digits(text: str) -> str:
    """The text with its small numbers in digits: 17 for "Seventeenth", 11 for "এগারো"."""
    text = _EN_WORDED.sub(lambda m: str(sum(_EN_VALUE[w.lower()] for w in m.groups() if w)), unicodedata.normalize("NFC", text))
    return _BN_WORDED.sub(lambda m: f"{_BN_VALUE[m.group(1)]}{m.group(2)}", text)


# Halves: "সাড়ে ৭ হাজার" is 7500, "সাড়ে ৩০০" 350, "সাড়ে ২৭ শতাংশ" 27.5, "দেড় লাখ"
# 150000. A clock's "সাড়ে ৭টা" stays as it is.
_SARE, _DER, _ARAI = (unicodedata.normalize("NFC", w) for w in ("সাড়ে", "দেড় ", "আড়াই "))
_BN_HALF = re.compile(rf"{_SARE}\s*(\d+)(?:\s*(হাজার|লাখ)|(?![\d.,]|\s*টা(?!কা)))")


def halves_to_digits(text: str, decimal: bool = False) -> str:
    """The text with its halves in digits: "সাড়ে ৭ হাজার" as "7 হাজার 500", or
    as "7.5 হাজার" (``decimal``)."""
    def digits(m: re.Match) -> str:
        n, unit = m.groups()
        if unit and not decimal:
            return f"{n} {unit} {'500' if unit == 'হাজার' else '50 হাজার'}"
        if unit:
            return f"{n}.5 {unit}"
        return str(int(n) + 50) if re.fullmatch(r"\d00", n) else f"{n}.5"

    text = unicodedata.normalize("NFC", normalize_digits(text or ""))
    return _BN_HALF.sub(digits, text.replace(_DER, f"{_SARE} 1 ").replace(_ARAI, f"{_SARE} 2 "))


def stated_numbers(text: str) -> set[str]:
    """The numbers a source states, in digits or in words: what a note made
    from it may state in digits."""
    worded = words_to_digits(text or "")
    many = {str(int(n or 1) * (12 if unit.lower() == "dozen" else 100)) for n, unit in _EN_MANY.findall(worded)}
    halves = extract_numbers(halves_to_digits(worded)) | extract_numbers(halves_to_digits(worded, decimal=True))
    return extract_numbers(text) | extract_numbers(worded) | halves | many


def jaccard(a: set[str], b: set[str]) -> float:
    if not a or not b:
        return 0.0
    return len(a & b) / len(a | b)


def truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    cut = text[:limit]
    # Prefer to cut at a sentence or line boundary.
    for sep in ("\n", "। ", ". "):
        idx = cut.rfind(sep)
        if idx > limit * 0.7:
            return cut[: idx + len(sep)].rstrip()
    return cut.rstrip()


# ---------------------------------------------------------------- Bengali clean-up
_ASCII_TO_BN = str.maketrans("0123456789", "০১২৩৪৫৬৭৮৯")
# A figure is never cut short: '60,000cr' is not '60,00' followed by '0cr'.
_ONE = r"[0-9০-৯](?:[0-9০-৯,.]*[0-9০-৯])?(?![0-9০-৯]|[.,][0-9০-৯])"
_NUM = rf"{_ONE}(?:\s?[-–]\s?{_ONE})?"  # a figure or a range (500-600)
_UNIT_BN = {
    "lakh crore": "লাখ কোটি", "lac crore": "লাখ কোটি", "crore": "কোটি", "cr": "কোটি", "lakh": "লাখ", "lac": "লাখ",
    "thousand": "হাজার", "thousand crore": "হাজার কোটি",
    "trillion": "ট্রিলিয়ন", "tn": "ট্রিলিয়ন", "billion": "বিলিয়ন", "bn": "বিলিয়ন", "b": "বিলিয়ন",
    "million": "মিলিয়ন", "mn": "মিলিয়ন", "m": "মিলিয়ন",
}
# 'lakh' is never the unit of 'lakh crore': a rejected 'lakh crore' must not be
# retried as 'lakh' ('Tk 1.39 lakh crore-...' read as Tk 1.39 lakh).
_EN_UNITS = (
    r"la(?:kh|c)s?\s+crores?|thousand\s+crores?|crores?|lakhs?(?!\s+crore)|lacs?(?!\s+crore)"
    r"|thousand(?!\s+crore)|trillions?|billions?|millions?|bn|mn|tn|cr"
)
_BN_UNITS = r"লাখ\s*কোটি|হাজার\s*কোটি|কোটি|লাখ(?!\s*কোটি)|হাজার(?!\s*কোটি)|ট্রিলিয়ন|বিলিয়ন|মিলিয়ন"
# A money amount in parts ('Tk 6 lakh 27 thousand', 'Tk 5 crore 50 lakh') is
# left as written: the currency word would land inside it.
# Not across a line break, and only a whole unit word ('১০ কোটিপতি' is a count
# of people); a unit with a case ending ends its amount ('Tk 500 কোটির 200 কোটি').
_THEN_FIGURE = (
    r"(?![^\S\r\n]*[0-9০-৯][0-9০-৯,.]*[^\S\r\n]*(?:(?:la(?:kh|c)|crore|thousand|hundred|trillion|billion|million)s?"
    r"(?![A-Za-z])|(?:লাখ|কোটি|হাজার|ট্রিলিয়ন|বিলিয়ন|মিলিয়ন)(?:েরও|ের|ে|রও|র|তে)?(?![\u0980-\u09FF])))"
)
# English unit words end at a non-letter ('$400m' and '$7.25b' only when
# attached; not 'Tk17k', whose figure would read 17000 after the change); a
# Bengali one may carry a case ending, which moves to the
# currency word ("কোটির" -> "কোটি টাকার", "বিলিয়নে" -> "বিলিয়ন ডলারে").
# Python's \b is unreliable after Bengali vowel signs, hence the explicit
# look-aheads.
_UNIT = (
    rf"(?:\s*(?P<en>{_EN_UNITS})(?![A-Za-z]){_THEN_FIGURE}|(?P<abbr>[mb])(?![A-Za-z])"
    rf"|\s*(?P<bn>{_BN_UNITS})(?:(?P<gen>েরও|ের|ে|রও|র|তে)(?![\u0980-\u09FF])|(?![\u0980-\u09FF]){_THEN_FIGURE}))"
)
# A money figure is converted only when the amount ends there: an unknown
# multiplier ('$1.3tr', 'Tk 10-lakh'), a Bengali unit with another ending, or
# a range whose unit comes after the second figure ('Tk 500 ও 600 কোটি')
# leaves the text as it is, so the amount readers see never changes.
_END = r"(?![A-Za-z\u0980-\u09FF])(?![-–][A-Za-z\u0980-\u09FF])"
# No unit: not the first figure of a range ('Tk 500-600 crore'), nor a figure
# whose unit follows.
_NO_UNIT = (
    r"(?!\s?[-–]\s?[0-9০-৯])"
    rf"(?!\s*(?:{_EN_UNITS}|{_BN_UNITS}|hundred))"
    r"(?!\s+(?:ও|এবং|থেকে|বা|and|to|or)\s+(?:(?:Tk|Taka|BDT)\.?|US\s?\$|\$|USD)?\s*[0-9০-৯])"
)
# A case ending after a hyphen ('crore-এর', 'বিলিয়ন-এ', 'Tk 50-এর') moves to
# the currency word as well, unless the unit already carries one.
_HYPHEN_CASE = r"(?(gen)|(?:[-–](?P<hgen>এরও|এর|এ|তে|রও|র)(?![\u0980-\u09FF]))?)"
_HGEN = {"এরও": "েরও", "এর": "ের", "এ": "ে", "তে": "তে", "রও": "রও", "র": "র"}
_MONEY_TAIL = rf"(?:{_UNIT}|{_NO_UNIT}){_HYPHEN_CASE}{_END}"
_TK = r"(?:Tk|Taka|BDT)\.?"
_USD = r"(?:\bUS\s?\$|(?<![A-Za-z])\$|\bUSD)"  # not 'R$' or 'A$' (other dollars and the real)
_TAKA = re.compile(rf"\b{_TK}\s*(?P<n>{_NUM}){_MONEY_TAIL}", re.I)
_DOLLAR = re.compile(rf"{_USD}\s*(?P<n>{_NUM}){_MONEY_TAIL}", re.I)
_POUND = re.compile(rf"£\s*(?P<n>{_NUM}){_MONEY_TAIL}", re.I)
_EURO = re.compile(rf"€\s*(?P<n>{_NUM}){_MONEY_TAIL}", re.I)
# 'Tk 140-Tk 150' is the range 'Tk 140-150'.
_REPEATED_CURRENCY = [
    re.compile(rf"(\b{_TK}\s*{_ONE}\s?[-–]\s?){_TK}\s*(?=[0-9০-৯])", re.I),
    re.compile(rf"({_USD}\s*{_ONE}\s?[-–]\s?)(?:US\s?\$|\$|USD)\s*(?=[0-9০-৯])", re.I),
]
# The currency word may already follow the amount ('Tk 500 কোটি টাকা').
_SAYS = {
    "টাকা": re.compile(r"\s*টাকা"), "ডলার": re.compile(r"\s*(?:মার্কিন\s*)?ডলার"),
    "পাউন্ড": re.compile(r"\s*(?:ব্রিটিশ\s*)?পাউন্ড"), "ইউরো": re.compile(r"\s*ইউরো"),
}
# A figure never starts inside another (no retrying along a long digit run).
_INSIDE_NUMBER = r"(?<![0-9০-৯])(?<![0-9০-৯][.,])"
_BARE_UNIT = re.compile(rf"{_INSIDE_NUMBER}(?P<n>{_NUM})\s*(?P<en>{_EN_UNITS})(?![A-Za-z])", re.I)
_AMOUNT = rf"{_INSIDE_NUMBER}(?P<n>{_NUM}(?:\s*(?:{_BN_UNITS}))?)"  # "2.5 মিলিয়ন tonnes" after the unit pass
# A case ending after a hyphen ('১৭%-এ', '45 percent-এর') joins the unit word,
# which ends in a consonant in every measure below: '১৭ শতাংশে', '৪৫ শতাংশের'.
_MEASURE_TAIL = r"(?:[-–](?P<hgen>এরও|এর|এ|তে|রও|র)(?![\u0980-\u09FFA-Za-z0-9$]))?"  # not glued to more text
_MEASURE_CASE = {"এরও": "েরও", "এর": "ের", "এ": "ে", "তে": "ে", "রও": "েরও", "র": "ের"}
_MEASURES = [
    (re.compile(rf"{_AMOUNT}\s*percentage points?(?![A-Za-z]){_MEASURE_TAIL}", re.I), "শতাংশ পয়েন্ট"),
    (re.compile(rf"{_AMOUNT}\s*(?:%|percent(?![A-Za-z])|per cent(?![A-Za-z])){_MEASURE_TAIL}", re.I), "শতাংশ"),
    (re.compile(rf"{_AMOUNT}\s*yards?(?![A-Za-z]){_MEASURE_TAIL}", re.I), "গজ"),
    (re.compile(rf"{_AMOUNT}\s*(?:km|kilomet(?:re|er)s?)(?![A-Za-z]){_MEASURE_TAIL}", re.I), "কিলোমিটার"),
    (re.compile(rf"{_AMOUNT}\s*(?:tonnes?|tons?)(?![A-Za-z]){_MEASURE_TAIL}", re.I), "টন"),
    (re.compile(rf"{_AMOUNT}\s*(?:MW|megawatts?)(?![A-Za-z]){_MEASURE_TAIL}"), "মেগাওয়াট"),
]
# '১.৫°C', '-180 °C', '২°সে'; without the sign ('২C-এর বেশি', as three November
# and December notes had it) only where the text is about heat, as '৫C' may
# also name a section or a class.
_DEGREES = rf"(?:(?<![0-9০-৯A-Za-z\u0980-\u09FF)])(?P<minus>[-−–])\s?)?{_INSIDE_NUMBER}(?P<n>{_NUM})"
_CELSIUS = re.compile(rf"{_DEGREES}\s*[°º]\s*(?:C(?![A-Za-z])|সে(?![\u0980-\u09FF])\.?){_MEASURE_TAIL}")
_BARE_CELSIUS = re.compile(rf"{_DEGREES}C(?![A-Za-z0-9]){_MEASURE_TAIL}")
_HEAT = re.compile(r"তাপমাত্রা|উষ্ণ|শিল্প[ -]?(?:যুগ|বিপ্লব|পূর্ব)")
# Bangladesh's fiscal year runs July-June: FY26 is 2025-26.
_FY = re.compile(
    r"\bFY\s?'?(\d{4}|\d{2})(?!\d)(?:\s?[-–/]\s?(\d{4}|\d{2})(?!\d))?"
    r"(\s*অর্থবছর|[-\s]?(?:এর|এ|সালের|সালে|সাল)(?![\u0980-\u09FF]))?"
)
_FY_SUFFIX = {"এর": " অর্থবছরের", "এ": " অর্থবছরে", "সালের": " অর্থবছরের", "সালে": " অর্থবছরে", "সাল": " অর্থবছর"}
_ASCII_RUN = re.compile(r"[0-9]+(?:[.,][0-9]+)*")  # one figure: 'PM2.5' and '3.5G' stay whole


def _fy(m: re.Match) -> str:
    a, b, tail = m.group(1), m.group(2), m.group(3) or ""
    word = _FY_SUFFIX.get(tail.lstrip("- "), tail if "অর্থবছর" in tail else " অর্থবছর")
    start = int(a) if len(a) == 4 else (1900 if int(a) >= 50 else 2000) + int(a)  # FY99 is 1998-99
    if b:  # FY2025-26 / FY25-26: the first year is the start
        end = int(b[-2:])
    else:  # FY26 / FY2026: the year it ends in
        end, start = start % 100, start - 1
    return f"{start}-{end:02d}{word}"


def _unit_bn(unit: str) -> str:
    key = re.sub(r"\s+", " ", unit.lower())
    if key not in _UNIT_BN:  # crores, lakhs, billions, lakhs crore
        key = re.sub(r"s(?= |$)", "", key)
    return _UNIT_BN.get(key, unit)


# The unit's case ending on the currency word: টাকা and ইউরো end in a vowel, ডলার and পাউন্ড don't.
_CASE = {
    "টাকা": {"ের": "র", "েরও": "রও", "ে": "য়", "তে": "য়", "র": "র", "রও": "রও"},
    "ডলার": {"ের": "ের", "েরও": "েরও", "ে": "ে", "তে": "ে", "র": "ের", "রও": "েরও"},
    "পাউন্ড": {"ের": "ের", "েরও": "েরও", "ে": "ে", "তে": "ে", "র": "ের", "রও": "েরও"},
    "ইউরো": {"ের": "র", "েরও": "রও", "ে": "তে", "তে": "তে", "র": "র", "রও": "রও"},
}


def _money(m: re.Match, currency: str) -> str:
    unit = m.group("en") or m.group("abbr") or m.group("bn")
    amount = f"{m.group('n')} {_unit_bn(unit)}" if unit else m.group("n")
    case = m.group("gen") or _HGEN.get(m.group("hgen") or "", "")
    if not case and _SAYS[currency].match(m.string, m.end()):
        return amount
    return f"{amount} {currency}{_CASE[currency].get(case, '')}"


def _celsius(m: re.Match) -> str:
    below = "মাইনাস " if m.group("minus") else ""
    return f"{below}{m.group('n')} ডিগ্রি সেলসিয়াস{_MEASURE_CASE.get(m.group('hgen') or '', '')}"


def _latin(c: str) -> bool:
    return c.isascii() and c.isalpha()


def _bn_digits(text: str) -> str:
    """ASCII digits to Bengali, except inside codes and names written in Latin
    script (COP31, G20, H5N1, COVID-19, 5G, 1/11)."""
    out, last = [], 0
    for m in _ASCII_RUN.finditer(text):
        s, e = m.span()
        prev = text[s - 1] if s else ""
        prev2 = text[s - 2] if s > 1 else ""
        nxt = text[e] if e < len(text) else ""
        if _latin(prev) or _latin(nxt) or "/" in (prev, nxt) or (prev == "-" and _latin(prev2)):
            continue
        out.append(text[last:s])
        out.append(m.group().translate(_ASCII_TO_BN))
        last = e
    out.append(text[last:])
    return "".join(out)


# A whole number in Western thousands groups, in Bengali digits ('২৩০,০০০',
# '১,২০০,০০০': half the six-digit figures in the November digests), is grouped
# the Bangladeshi way ('২,৩০,০০০', '১২,০০,০০০'); 4-5 digit figures read the same
# either way, and Bengali groups ('৬,২৭,৪০০') never match.
# A list written without spaces is left as it is ("দণ্ডবিধির ৩০২,৩০৭ ও ৩৪
# ধারায়", "অনুচ্ছেদ ১০২,১০৩", "৩০২,৩০৪ ধারা", "ISBN: 978,...").
_WESTERN_GROUPS = re.compile(r"(?<![০-৯,.])[০-৯]{1,3}(?:,[০-৯]{3})+(?![০-৯]|,[০-৯])")
_LIST_GOES_ON = re.compile(r"\s*(?:ও|এবং|বা|and|or)\s*[০-৯0-9]{1,3}(?![০-৯0-9,])")
_LABELLED = re.compile(r"(?:ধারা|অনুচ্ছেদ|নম্বর|নং|ISBN|No\.?)\S{0,3}[\s:]*$", re.I)
_LABEL_AFTER = re.compile(r"\s*(?:নং\s*)?(?:ধারা|উপধারা|অনুচ্ছেদ)")


def _bangladeshi_groups(m: re.Match) -> str:
    digits = m.group().replace(",", "")
    if (len(digits) < 6 or _LIST_GOES_ON.match(m.string, m.end()) or _LABEL_AFTER.match(m.string, m.end())
            or _LABELLED.search(m.string, max(0, m.start() - 16), m.start())):
        return m.group()
    head, groups = digits[:-3], [digits[-3:]]
    while len(head) > 2:
        head, groups = head[:-2], [head[-2:], *groups]
    return ",".join([head, *groups])


def group_figures(text: str) -> str:
    """Only the regrouping bengalify ends with (Western thousands groups to
    Bangladeshi ones): for text it does not process, or wrote before it did
    (digests stored before 12-04, GK statements, quiz stems), so one edition
    shows one grouping."""
    return _WESTERN_GROUPS.sub(_bangladeshi_groups, text) if text else ""


_NUMBER = re.compile(r"[0-9০-৯][0-9০-৯.,]*[0-9০-৯]")


def _one_digit_set(m: re.Match) -> str:
    s = m.group()
    return s.translate(_ASCII_TO_BN) if s.translate(_BENGALI_DIGITS) != s and s.translate(_ASCII_TO_BN) != s else s


def unify_digits(text: str) -> str:
    """Bengali digits throughout a number a model wrote in both sets ('১৮.1'
    -> '১৮.১'), for text bengalify does not process (quiz stems). A number
    wholly in ASCII digits is left as it is ('COP31', 'Industry 100')."""
    return _NUMBER.sub(_one_digit_set, text) if text else ""


def bengalify(text: str) -> str:
    """Deterministic clean-up of model-written Bengali: money, units and fiscal
    years in Bengali words ('Tk 22,213 crore' -> '২২,২১৩ কোটি টাকা', '$2.1
    billion' -> '২.১ বিলিয়ন ডলার', '32.78 percent' -> '৩২.৭৮ শতাংশ', 'FY25' ->
    '২০২৪-২৫ অর্থবছর') and Bengali digits. Values never change, and
    ``extract_numbers`` reads both digit forms, so grounding checks see the
    same numbers before and after (fiscal years add the start year)."""
    if not text:
        return text or ""
    text = _FY.sub(_fy, text)
    for rx in _REPEATED_CURRENCY:
        text = rx.sub(r"\1", text)
    text = _TAKA.sub(lambda m: _money(m, "টাকা"), text)
    text = _DOLLAR.sub(lambda m: _money(m, "ডলার"), text)
    text = _POUND.sub(lambda m: _money(m, "পাউন্ড"), text)
    text = _EURO.sub(lambda m: _money(m, "ইউরো"), text)
    text = _BARE_UNIT.sub(lambda m: f"{m.group('n')} {_unit_bn(m.group('en'))}", text)
    for rx, word in _MEASURES:
        text = rx.sub(lambda m, w=word: f"{m.group('n')} {w}{_MEASURE_CASE.get(m.group('hgen') or '', '')}", text)
    text = _CELSIUS.sub(_celsius, text)
    if _HEAT.search(text):
        text = _BARE_CELSIUS.sub(_celsius, text)
    return group_figures(_bn_digits(text))
