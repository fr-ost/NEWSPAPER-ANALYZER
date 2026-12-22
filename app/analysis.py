"""Stages D-F: fetch article text, analyse it, validate and ground the note."""

from __future__ import annotations

import logging
import re
import unicodedata
from dataclasses import dataclass, replace

from .config import SUBJECTS
from .deduplicator import distinctive_numbers
from .grounding import clean_model_text, close_to_quote, filter_unsupported_sentences, foreign_words, numbers_supported, verify_fact
from .llm import InvalidResponseError, LLMClient, LLMRequest
from .named_time import JULY, MARCH, name_time
from .prompts import ANALYSIS_SYSTEM, analysis_prompt, foreign_words_note, headline_note, own_words_note
from .scoring import ScoreError, validate_criteria, weighted_score
from .util import bengalify, dhaka_time, extract_numbers, jaccard, normalize_digits, one_of, stated_numbers, tokens

log = logging.getLogger(__name__)

MAX_FACTS = 6
MAX_CLAIMS = 2
MAX_PRELIMS = 3
MAX_WRITTEN_POINTS = 3
FACT_KINDS = {"number", "name", "date", "place", "institution", "rank", "law_policy", "other"}
SAME_FACT_JACCARD = 0.6  # token overlap at which two facts (or a fact and a claim) say the same thing
MIN_FOLLOWUP_FACTS = 2
MAX_HEADLINE_FACT = 130  # a longer fact makes no headline while there is a shorter one
# A note with English left in its Bengali, or with a figure in its headline
# that the source doesn't state, is asked for once more, unless that would eat
# into the calls the run still needs (other stories, the quiz).
KEEP_CALLS = 14


def _nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text or "")


def _rx(pattern: str) -> re.Pattern:
    # Letters such as য় and ড় have two Unicode spellings: compare both sides in NFC.
    return re.compile(_nfc(pattern), re.I)


_BN = "\u0980-\u09FF"
# Relative time: wrong as soon as the fact is reread on another day (quiz, weekly revision).
_RELATIVE_TIME = _rx(
    r"আজ[ ,।]|আজকের|গতকাল|আগামীকাল|(?:শনি|রবি|রোব|সোম|মঙ্গল|বুধ|বৃহস্পতি|শুক্র)বার|চলতি (?:বছর|মাস)"
    r"|গত (?:বছর|মাস|সপ্তাহ)|এ বছর|টার দিকে"
    # "আগামী সপ্তাহে", "আগামী ছয় মাসে", "আগামী অর্থবছরে" (not "আগামী ২০২৭-২৮ অর্থবছরে")
    r"|আগামী\s+(?:[^\s।\d০-৯]+\s+)?(?:দিন|সপ্তাহ|মাস|বছর|অর্থবছর)"
)
# Not durable knowledge: procedure, one person's age (not an age group such as ১০-২৪), casualty
# counts, what someone said, forecasts and hedges.
_NOT_DURABLE = _rx(
    r"পৃষ্ঠা|সাক্ষাৎকার|নমুনা|(?<![\d০-৯\-–])[\d০-৯]+ বছর বয়সী|ভোট দেন|নিহত|আহত|নিখোঁজ|বাস্তুচ্যুত|বলেছেন|বলেছে|বলেন|জানিয়েছে"
    r"|জানান|দাবি|অভিযোগ|আশঙ্কা|সূত্র(?!পাত)|মন্তব্য|বর্ণনা করা হয়েছে|হতে পারে|পারত|প্রাক্কলন|পূর্বাভাস"
    r"|অনুমান|আশা কর"
)
# A fact that leans on the previous sentence ("এটি", "তিনি") doesn't stand alone.
# Also "the report", "the order" (প্রতিবেদনটি, আদেশটির) and "the year before" at the start.
_THE_NOUN = (
    "বিষয়|ঘটনা|প্রতিবেদন|আদেশ|নির্দেশ|নির্দেশনা|প্রকল্প|নোটিফিকেশন|প্রজ্ঞাপন|পরিপত্র|টার্মিনাল|সংস্থা|দেশ|আইন|বিল"
    "|চুক্তি|সমঝোতা|সিদ্ধান্ত|উদ্যোগ|কর্মসূচি|সম্মেলন|সেতু|কেন্দ্র|বিদ্যুৎকেন্দ্র|তালিকা|সূচক|জরিপ|গবেষণা|নীতি"
    "|অধ্যাদেশ|বিধিমালা|সংশোধনী|প্রস্তাব|মামলা|রায়|কমিশন|ব্যাংক|কোম্পানি|প্রতিষ্ঠান|কারখানা|শহর|এলাকা|অঞ্চল"
    "|বন্দর|বিমানবন্দর|ভবন|সড়ক|মহাসড়ক|রেললাইন|দল|জোট|সংগঠন|ঘোষণা|পরিকল্পনা|অভিযান|মিশন|উপগ্রহ|টিকা|রোগ"
    "|ঝড়|ঘূর্ণিঝড়|পদক্ষেপ|তহবিল|ঋণ|প্রক্রিয়া|ব্যবস্থা|পুরস্কার|প্রতিযোগিতা|টুর্নামেন্ট|নির্বাচন"
)
_DEICTIC_START = _rx(
    r"^(?:এটি|এটা|এই |এ |এর |এতে|এসব|এগুলো|এখানে|সেখানে|সেই|তিনি|তারা|তাঁরা|তাদের|তাঁদের|তাঁর|তার |ওই|উক্ত"
    rf"|(?:{_THE_NOUN})টি(?:র|তে|কে)?(?![{_BN}])|আগের (?:বছর|মাস|সপ্তাহ))"
)
_NO_COMMENT = _rx(r"মন্তব্য করেনি|মন্তব্য করেননি|মন্তব্য পাওয়া যায়নি|সাড়া দেয়নি|সাড়া দেননি|মন্তব্য করতে রাজি")
_YEAR_ANY = re.compile(r"(?<!\d)(?:1[89]|2[01])\d\d(?!\d)")
_BRACKETS = re.compile(r"\([^)]*\)|\[[^\]]*\]")
_LATIN_WORD = re.compile(r"(?<![A-Za-z])[a-z][a-z'-]{2,}(?![A-Za-z])")
_GROUPED = re.compile(r"\d+(?:,\d+)+")
_GROUPING_OK = re.compile(r"\d{1,3}(?:,\d{3})+|\d{1,2}(?:,\d{2})*,\d{3}")  # 1,234,567 or 12,34,567
_BAD_SPEAKER = _rx(r"^(?:প্রতিবেদন|report|washington|রিপোর্ট)")
# Model-internal wording that must not reach readers.
_TOPIC_ID = re.compile(r"\s*[\[(]?\b(?:bd|int|fp|sci|env|rep|geo|awd)_[a-z_]+\b[\])]?")
_META = _rx(
    r"সিলেবাস|শিরোনামে|লেখাটিতে|খবরটিতে|খবরটির|প্রতিবেদনটিতে|সংবাদটির|সংবাদটিতে|বিএসসি|প্রশ্ন আসতে পারে"
    r"|দেখানো যায়|ব্যাখ্যা করা যায়|তুলে ধরা যায়"
)
# "In the light of this news/report": the question must be about the issue. Only the
# demonstrative forms (-টির) are cut; "FAO-এর প্রতিবেদনের আলোকে" names a real report and stays.
# Starts only where a whitespace run starts, so a long run is scanned once, not once per space.
_ARTICLE_LENS = _rx(r"(?<!\s)(?:\s*[—,])?\s*(?:সংবাদটির|প্রতিবেদনটির|খবরটির|লেখাটির)\s*আলোকে(?:\s*[,—])?")
_OUTLET = _rx(r"বিবিসি|\bbbc\b|প্রথম আলো|ডেইলি স্টার|daily star|রয়টার্স|reuters|এএফপি|\bafp\b|আল জাজিরা|সংবাদটি|প্রতিবেদনটি|খবরটি")

# Gregorian months as written in Bengali, with the English forms an evidence quote may use.
_MONTHS = [
    (1, r"জানুয়ার[িী]", ("january", "jan")),
    (2, r"ফেব্রুয়ার[িী]", ("february", "feb")),
    (3, MARCH, ("march", "mar")),
    (4, r"এপ্রিল", ("april", "apr")),
    (5, rf"মে(?![{_BN}])", ("may",)),
    (6, r"জুন(?!িয়)", ("june", "jun")),
    (7, JULY, ("july", "jul")),
    (8, r"আগস্ট|আগষ্ট", ("august", "aug")),
    (9, r"সেপ্টেম্বর", ("september", "sept", "sep")),
    (10, r"অক্টোবর", ("october", "oct")),
    (11, r"নভেম্বর", ("november", "nov")),
    (12, r"ডিসেম্বর", ("december", "dec")),
]
# English month names are matched with their capital (news copy always has
# one), and "May", "March" and "Mar" only beside a day, a year or a
# preposition, so the verb "may" and "a march" are not read as months.
# A quarter, not the word: "প্রান্তিক গোষ্ঠী" (marginalised groups) and
# "ত্রৈমাসিক ব্যয়" (quarterly spending) are not one, nor "মে" in "গ্রামে
# প্রান্তিক কৃষক" or "শেষ" in "বিশেষ"; "৩য় প্রান্তিক" is. Its year is never
# implied: October-December is reported in January, and প্রথম প্রান্তিক is
# often the fiscal year's (July-September).
_QUARTER_MONTH = r"জানুয়ার[িী]|ফেব্রুয়ার[িী]|মার্চ|এপ্রিল|মে|জুন|জুলাই|আগস্ট|আগষ্ট|সেপ্টেম্বর|অক্টোবর|নভেম্বর|ডিসেম্বর"
_MARGINAL = (r"(?:জন)?গোষ্ঠী|জনগণ|জনপদ|মানুষ|কৃষক|চাষি|চাষী|খামারি|জেলে|নারী|শিশু|পরিবার|শ্রেণি|শ্রেণী"
             r"|এলাকা|অঞ্চল|পর্যায়|উদ্যোক্তা|ব্যবসায়ী")
QUARTER = _rx(
    rf"(?<![{_BN}])(?:প্রথম|দ্বিতীয়|তৃতীয়|চতুর্থ|শেষ|সর্বশেষ|আগের|গত|বিগত|পূর্ববর্তী|চলতি|এই|(?:এর|তার)?পরের|আগামী|[১-৪1-4](?:ম|য়|র্থ)"
    rf"|(?:{_QUARTER_MONTH})(?:\s*[-–]\s*(?:{_QUARTER_MONTH}))?)\s*(?:প্রান্তিক(?!\s*(?:{_MARGINAL}))|ত্রৈমাসিক)"
    rf"|(?:প্রান্তিক|ত্রৈমাসিক)(?:ে|ের|টি|টিতে)(?![{_BN}])"
    r"|\b(?:first|second|third|fourth|final)\s+quarter\b|(?<![A-Za-z0-9])Q[1-4](?![0-9])"
)
_EN_BEFORE = (
    r"(?:\b(?:[Ii]n|[Oo]n|[Bb]y|[Oo]f|[Ss]ince|[Uu]ntil|[Ff]rom|[Tt]o|[Tt]hrough|[Bb]efore|[Aa]fter|[Bb]etween|and"
    r"|[Ee]arly|[Mm]id|[Ll]ate|[Ee]nd|[Ll]ast|[Nn]ext|[Tt]his)[\s-]+|\d{1,2}(?:st|nd|rd|th)?\s+)"
)
_EN_AFTER = r"(?=\s*\d|,\s*\d|-\s*[A-Z])"


def _en_month(names: tuple[str, ...]) -> re.Pattern:
    if names[0] in ("may", "march"):
        dated = "|".join(n.capitalize() for n in names)
        return re.compile(rf"{_EN_BEFORE}(?:{dated})\b|\b(?:{dated})\b{_EN_AFTER}")
    return re.compile(r"\b(?:" + "|".join([n.capitalize() for n in names] + [names[0].upper()]) + r")\b")


_MONTHS = [(n, _rx(rf"(?<![{_BN}])(?:{bn})"), _en_month(en)) for n, bn, en in _MONTHS]


def months_named(text: str) -> set[int]:
    """The Gregorian months a text names (1-12), in Bengali or English."""
    text = _nfc(text)
    return {n for n, bn, en in _MONTHS if bn.search(text) or en.search(text)}


def month_years(published_at: str | None) -> tuple[int, dict[int, int]] | None:
    """The publication year and the year of each month a story may name
    without one: the publication month and the month before (December is last
    year's in a January story). Any other month can be next year's ("from
    January" in December) or last year's, so its year has to come from the
    source. Dates are taken in Bangladesh time."""
    dt = dhaka_time(published_at)
    if not dt:
        return None
    before = (dt.month - 2) % 12 + 1
    return dt.year, {dt.month: dt.year, before: dt.year if dt.month > 1 else dt.year - 1}


def implied_years(text: str, published_at: str | None) -> frozenset[str]:
    """Years ``text`` may state that its source leaves out: the publication
    year for a text that names no month; for one that names months, the years
    of those months when each is the publication month or the month before,
    and none otherwise (nor when those months' years differ, nor for a
    quarter: a January story's "fourth quarter" is last year's)."""
    known = month_years(published_at)
    if not known or QUARTER.search(_nfc(text)):
        return frozenset()
    year, by_month = known
    named = months_named(text)
    if not named:
        return frozenset({str(year)})
    # Every month must be in the window and share one year: in a January story
    # naming December and January, either year could go on either month.
    years = {by_month[m] for m in named} if named <= by_month.keys() else set()
    return frozenset({str(years.pop())}) if len(years) == 1 else frozenset()


# A year the quote gives in words, counted from Published ("at the end of
# September this year"): the fact may name it whatever its months.
_QUOTED_YEAR = [
    (0, _rx(rf"\b(?:this|current)\s+year\b|(?<![{_BN}])(?:চলতি|এ|এই)\s+বছর")),
    (-1, _rx(rf"\blast\s+year\b|(?<![{_BN}])গত\s+বছর")),
    (1, _rx(rf"\bnext\s+year\b|(?<![{_BN}])আগামী\s+বছর")),
]


def quoted_years(evidence: str, published_at: str | None) -> frozenset[str]:
    """Calendar years an evidence quote names in words ("this year", "last
    year", "next year"), counted from the publication date."""
    known = month_years(published_at)
    if not known:
        return frozenset()
    text = _nfc(evidence)
    years = {known[0] + shift for shift, rx in _QUOTED_YEAR if rx.search(text)}
    # In January "in December … the same month last year" means the December before.
    if known[0] - 1 in years and any(known[1].get(month) == known[0] - 1 for month in months_named(text)):
        years.add(known[0] - 2)
    return frozenset(map(str, years))


def standalone(fact: str) -> bool:
    """A fact that still reads correctly on another day and out of its story
    (used for the quiz and the weekly revision too)."""
    text = _nfc(fact)
    return not (_RELATIVE_TIME.search(text) or _DEICTIC_START.match(text))


def prelims_ok(fact: str, kind: str = "other") -> bool:
    """Whether a verified fact may go in the "memorise for prelims" list,
    whatever the model flagged: durable, standalone, dated when it is a date,
    and written in Bengali."""
    text = _nfc(fact)
    if not standalone(text) or _NOT_DURABLE.search(text):
        return False
    # A date, or a month, without its year is ambiguous a year later (a yearless "নভেম্বরে ...
    # ৪ বিলিয়ন ডলার" once became a quiz about the wrong November).
    if not _YEAR_ANY.search(normalize_digits(text)) and (kind == "date" or any(bn.search(text) for _, bn, _ in _MONTHS)):
        return False
    return len(_LATIN_WORD.findall(_BRACKETS.sub(" ", text))) < 2


def _months_supported(fact: str, evidence: str, published_at: str | None) -> bool:
    """Every month the fact names is in the evidence (Bengali or English), so a
    one-month figure can't become "জুলাই-নভেম্বর". The publication month and
    the one before are exempt: the source may say "this month" or "last month"."""
    known = month_years(published_at)
    exempt = set(known[1]) if known else set()
    text, ev = _nfc(fact), _nfc(evidence)
    for n, bn, en in _MONTHS:
        if n not in exempt and (bn.search(text) or en.search(text)) and not (bn.search(ev) or en.search(ev)):
            return False
    return True


def _grouping_ok(text: str) -> bool:
    """Comma-grouped figures are well formed (1,234,567 or 12,34,567); a
    garbled '18,505,95' would otherwise pass once commas are stripped."""
    return all(_GROUPING_OK.fullmatch(g) for g in _GROUPED.findall(normalize_digits(text)))


def _same_as(text: str, others: list[str]) -> bool:
    """Two facts say the same thing: most words shared, or exactly the same two
    or more figures ("৫০ শতাংশ বেড়ে ৩১ মিলিয়ন" / "৩১ মিলিয়নে পৌঁছেছে, ৫০ শতাংশ বেশি")."""
    words, numbers = set(tokens(text)), extract_numbers(text)
    for other in others:
        if jaccard(words, set(tokens(other))) >= SAME_FACT_JACCARD:
            return True
        if len(numbers) >= 2 and numbers == extract_numbers(other):
            return True
    return False


def _restates(fact: str, earlier: list[str]) -> bool:
    """For follow-ups: the fact repeats one the reader already received."""
    numbers = distinctive_numbers([fact])
    if numbers and numbers <= distinctive_numbers(earlier):
        return True
    return _same_as(fact, earlier)


def _reader_text(text: str) -> str:
    """Bengali clean-up and no internal topic ids, for every reader-facing field."""
    return bengalify(_TOPIC_ID.sub("", text)).strip()


def _shown_time(published_at: str | None) -> str | None:
    """The publication time as the model sees it: Bangladesh time, the date
    the rules count months and years from."""
    dt = dhaka_time(published_at)
    return dt.strftime("%Y-%m-%d %H:%M (Bangladesh time)") if dt else published_at


class AnalysisRejected(Exception):
    """The model judged the story irrelevant or the evidence insufficient."""


@dataclass
class AnalysisInput:
    mode: str  # "full" | "excerpt_only"
    text: str
    article_id: str


def allowed_numbers_for(source_text: str, headline: str, published_at: str | None) -> set[str]:
    """Numbers the notes may use: the source's, and the publication day and
    month. The publication year is added per sentence (implied_years), so
    "২০২৬ সালের ১ জানুয়ারি" in a December 2026 story is not let through."""
    allowed = stated_numbers(source_text) | stated_numbers(headline)
    dt = dhaka_time(published_at)
    if dt:
        allowed |= {str(dt.day), f"{dt.day:02d}", str(dt.month)}
    return allowed


def validate_analysis(
    raw: object,
    source_text: str,
    headline: str,
    published_at: str | None,
    weights: dict[str, float],
    profile=None,
    min_syllabus_relevance: float = 0,
    followup: dict | None = None,
) -> dict:
    """Validate and ground a model analysis. Returns a note dict.

    Raises InvalidResponseError for malformed output and AnalysisRejected when
    the story should not be included.
    """
    if not isinstance(raw, dict):
        raise InvalidResponseError("Analysis response is not an object")
    if raw.get("relevant") is False:
        raise AnalysisRejected(clean_model_text(raw.get("rejection_reason"), 300) or "Model judged it not BCS-relevant")
    if raw.get("evidence_sufficient") is False:
        raise AnalysisRejected(clean_model_text(raw.get("rejection_reason"), 300) or "Insufficient evidence")
    try:
        criteria = validate_criteria(raw.get("scores"))
    except ScoreError as exc:
        raise InvalidResponseError(f"Invalid scores: {exc}") from exc
    topic = None
    if profile is not None:
        topic = raw.get("syllabus_topic") if one_of(raw.get("syllabus_topic"), profile.topics) else None
        if topic is None:
            raise AnalysisRejected("No BCS syllabus topic fits this item")
    if criteria["syllabus_relevance"] < min_syllabus_relevance:
        raise AnalysisRejected(f"Syllabus relevance {criteria['syllabus_relevance']:g} below {min_syllabus_relevance:g}")

    allowed = allowed_numbers_for(source_text, headline, published_at)

    def years_for(sentence: str) -> frozenset[str]:
        return implied_years(sentence, published_at)

    def dated(text: str, quote: str = "") -> str:
        return name_time(text, published_at, (topic or "").startswith("bd_"), quote)

    dropped = 0
    earlier_facts = [f for f in (followup or {}).get("facts") or [] if isinstance(f, str)]

    # Claims first: a key fact that only restates a claim is dropped below.
    claims = []
    for item in (raw.get("attributed_claims") or [])[: MAX_CLAIMS * 2]:
        if not isinstance(item, dict):
            continue
        claim = clean_model_text(item.get("claim"), 300)
        who = clean_model_text(item.get("attributed_to"), 140)
        # "X: X said ..." reads badly (the speaker is shown separately), but only a whole
        # word is the speaker: 'পোল্যান্ড' must not be cut from 'পোল্যান্ডের'.
        if who and claim.startswith(who) and (len(claim) == len(who) or claim[len(who)] in " :,-—"):
            claim = claim[len(who):].lstrip(" :,-—").strip()
        evidence = clean_model_text(item.get("evidence"), 500)
        if (
            who and "/" not in who and not _BAD_SPEAKER.match(_nfc(who))
            and verify_fact(claim, evidence, source_text, implied_years(claim, published_at) | quoted_years(evidence, published_at))
            and _months_supported(claim, evidence, published_at)
        ):
            claims.append({"claim": _reader_text(claim), "attributed_to": who, "evidence": evidence})
        else:
            dropped += 1
        if len(claims) >= MAX_CLAIMS:
            break
    claim_texts = [c["claim"] for c in claims]

    facts = []
    restated = 0
    raw_facts = raw.get("key_facts")
    if not isinstance(raw_facts, list):
        raise InvalidResponseError("key_facts must be a list")
    for item in raw_facts[: MAX_FACTS * 2]:
        if not isinstance(item, dict):
            dropped += 1
            continue
        fact = clean_model_text(item.get("fact"), 300)
        evidence = clean_model_text(item.get("evidence"), 500)
        if not (
            verify_fact(fact, evidence, source_text, implied_years(fact, published_at) | quoted_years(evidence, published_at))
            and _months_supported(fact, evidence, published_at)
            and _grouping_ok(fact)
            and not _NO_COMMENT.search(_nfc(fact))
        ):
            dropped += 1
            continue
        fact = _reader_text(fact)
        if earlier_facts and _restates(dated(fact, evidence), earlier_facts):
            restated += 1
            continue
        if _same_as(fact, claim_texts) or _same_as(fact, [f["fact"] for f in facts]):
            dropped += 1
            continue
        kind = item.get("kind") if one_of(item.get("kind"), FACT_KINDS) else "other"
        # Only the first few durable facts make the "memorise for prelims" list.
        prelims = item.get("prelims") is True and prelims_ok(dated(fact, evidence), kind) and sum(f["prelims"] for f in facts) < MAX_PRELIMS
        facts.append({"fact": fact, "evidence": evidence, "kind": kind, "prelims": prelims})
        if len(facts) >= MAX_FACTS:
            break

    sections = {}
    for key, limit in (("what_happened", 700), ("why_it_matters", 500), ("whats_new", 300), ("background_context", 400)):
        # The summary is factual reporting; meta text is policed in the analysis fields.
        banned = None if key == "what_happened" else _META
        text, n = filter_unsupported_sentences(
            _TOPIC_ID.sub("", clean_model_text(raw.get(key), limit)), allowed, banned, years_for, whole=key != "why_it_matters",
        )
        sections[key] = bengalify(text)
        dropped += n
    if not followup:
        sections["whats_new"] = ""
    points = []
    raw_points = raw.get("written_points") if isinstance(raw.get("written_points"), list) else []
    for point in raw_points[: MAX_WRITTEN_POINTS * 2]:
        text, n = filter_unsupported_sentences(_TOPIC_ID.sub("", clean_model_text(point, 260)), allowed, _META, years_for)
        dropped += n
        if text and len(points) < MAX_WRITTEN_POINTS:
            points.append(bengalify(text))

    if earlier_facts and len(facts) < MIN_FOLLOWUP_FACTS:
        raise AnalysisRejected(f"Follow-up repeats the earlier story ({restated} facts already sent, {len(facts)} new)")
    if not facts:
        raise AnalysisRejected("No key fact could be verified against the source text")
    if not sections["what_happened"]:
        # No sentence of the summary could stay. The facts are each proven by a quote: two of them tell the story.
        if len(facts) < 2:
            raise AnalysisRejected("Summary could not be grounded in the source text")
        sections["what_happened"] = " ".join(f"{f['fact'].rstrip('। ')}।" for f in facts[:2])

    categories = [c for c in raw.get("categories") or [] if isinstance(c, str) and c in SUBJECTS]
    if topic is not None:
        categories.insert(0, profile.topics[topic].subject)  # the topic's subject is authoritative
    categories = list(dict.fromkeys(categories))[:2]
    # Derived, not asked: memorisable facts make it prelims material; a real
    # written-exam angle (by the calibrated score) makes it written material.
    has_prelims = any(f["prelims"] for f in facts)
    written = criteria["written_potential"] >= 7 and bool(points)
    focus = "both" if has_prelims and written else "written" if written else "prelims"
    institutions = [clean_model_text(x, 120) for x in (raw.get("institutions") or []) if isinstance(x, str)][:8]

    # The headline's figure must be grounded: an invented number there is the most visible
    # error of all. A grounded figure missing from the facts is only logged (prompt issue).
    headline_bn = _TOPIC_ID.sub("", clean_model_text(raw.get("headline_bn"), 200)).strip()
    unproven = ""
    if headline_bn and not numbers_supported(headline_bn, allowed | implied_years(headline_bn, published_at)):
        log.info("Headline figure not in the source, using a fact: %s", headline_bn[:80])
        unproven, texts = headline_bn, [f["fact"].rstrip("। ") for f in facts]  # already cleaned up
        headline_bn = clean_model_text(next((t for t in texts if len(t) <= MAX_HEADLINE_FACT), texts[0]), 200)
    elif headline_bn:
        if distinctive_numbers([headline_bn]) - extract_numbers(" ".join(f["fact"] for f in facts)):
            log.info("headline_fact_missing: %s", headline_bn[:80])
        headline_bn = bengalify(headline_bn)

    # Last: up to here the note's own words were compared with each other and with the source.
    for f in facts:
        f["fact"] = dated(f["fact"], f["evidence"])
    for c in claims:
        c["claim"] = dated(c["claim"], c["evidence"])

    return {
        "headline_bn": dated(headline_bn) or headline,
        "unproven_headline": unproven,  # for a second try; not kept (see analyse)
        "categories": categories,
        "syllabus_topic": topic,
        "likely_question": dated(_likely_question(raw.get("likely_question"))),
        "exam_focus": focus,
        "key_facts": facts,
        "attributed_claims": claims,
        "written_points": [dated(p) for p in points],
        "institutions": [i for i in institutions if i],
        "criteria": criteria,
        "score": weighted_score(criteria, weights),
        "unsupported_dropped": dropped,
        "restated_dropped": restated,
        **{key: dated(text) for key, text in sections.items()},
    }


def _likely_question(value: object) -> str:
    """An issue-based written question: never "in the light of this report"
    or an outlet, never English prose."""
    question = re.sub(r"\s+", " ", _ARTICLE_LENS.sub(" ", _nfc(_TOPIC_ID.sub("", clean_model_text(value, 300))))).strip()
    if not question or _OUTLET.search(_nfc(question)) or _LATIN_WORD.search(_BRACKETS.sub(" ", question)):
        return ""
    return bengalify(question)


def _foreign_words(note: dict) -> list[str]:
    """What is left in English, or half in English, in what readers see of a note."""
    texts = [note[k] for k in ("headline_bn", "what_happened", "why_it_matters", "whats_new", "background_context", "likely_question")]
    texts += [f["fact"] for f in note["key_facts"]] + [t for c in note["attributed_claims"] for t in (c["claim"], c["attributed_to"])]
    return [w for t in [*texts, *note["written_points"]] for w in foreign_words(t)]


def close_facts(note: dict) -> list[str]:
    """The key facts that are nearly their Bengali source's own sentence."""
    names = [*(note.get("institutions") or []), *(c["attributed_to"] for c in note.get("attributed_claims") or [])]
    return [f["fact"] for f in note["key_facts"] if close_to_quote(f["fact"], f["evidence"], names)]


def analyse(
    client: LLMClient,
    inp: AnalysisInput,
    headline: str,
    source_name: str,
    published_at: str | None,
    weights: dict[str, float],
    profile=None,
    min_syllabus_relevance: float = 0,
    followup: dict | None = None,
) -> dict:
    """``followup``: an earlier, already-sent story this one follows up
    (date, headline, new_development from screening)."""
    request = LLMRequest(
        task="analysis",
        system=ANALYSIS_SYSTEM,
        prompt=analysis_prompt(headline, source_name, _shown_time(published_at), inp.mode, inp.text, profile, followup),
        payload={"headline": headline, "source": source_name, "mode": inp.mode, "text": inp.text, "published": published_at},
    )

    def ask(req: LLMRequest) -> tuple[dict, list[str], str]:
        note = validate_analysis(
            client.generate_json(req), inp.text, headline, published_at, weights, profile, min_syllabus_relevance, followup)
        return note, _foreign_words(note), note.pop("unproven_headline")

    note, left, unproven = ask(request)
    if (left or unproven) and getattr(client, "spare_calls", 0) > KEEP_CALLS:
        log.info(
            "%d word(s) left in English%s in the note on %s: asking once more",
            len(left), " and an unproven headline" if unproven else "", headline[:80])
        try:
            wanted = (foreign_words_note(left) if left else "") + (headline_note(unproven) if unproven else "")
            close = close_facts(note)  # no reason to ask again, but one more thing to say
            wanted += own_words_note(close) if close else ""
            again, still, wrong = ask(replace(request, prompt=request.prompt + wanted))
            # Not at the price of the facts the note is there for: one at most, and none for the sake of its wording.
            if len(still) + bool(wrong) < len(left) + bool(unproven) and len(again["key_facts"]) + (not close) >= len(note["key_facts"]):
                note, left = again, still
        except Exception as exc:  # whatever happened, the first note is still good
            log.info("The second try gave no note (%s); keeping the first", type(exc).__name__)
    if left:
        log.warning("english_left: %d in the note on %s: %s", len(left), headline[:80], "; ".join(left)[:200])
    note["mode"] = inp.mode
    note["analysed_article_id"] = inp.article_id
    if followup:
        note["followup_of"] = {k: followup.get(k) for k in ("event_id", "date", "headline")}
    return note
