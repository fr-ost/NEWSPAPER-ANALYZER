"""Stage G: generate and strictly validate MCQs from verified facts.

Code, not the model, decides what ships. Every candidate passes structural,
wording, grounding and option rules (an audit of the first 46 delivered
quizzes found the targets of each rule), and a GK question is the exact
question the static-GK check verified. The best valid candidates then get a
blind answer-key check, on a second model when one is configured
(``verify_mcqs``); when that check cannot run, the deterministic rules alone
decide. A fact quizzed in the last ``MCQ_MEMORY_DAYS`` days
(``state["mcq_history"]``) is not asked again.
"""

from __future__ import annotations

import hashlib
import itertools
import logging
import random
import re
import unicodedata
from dataclasses import dataclass, field
from datetime import date, timedelta

from .analysis import JULY, MARCH, QUARTER, implied_years, months_named, standalone
from .config import SUBJECTS
from .enrichment import answer_key, same_subject
from .grounding import clean_model_text, mixed_words
from .llm import InvalidResponseError, LLMClient, LLMError, LLMRequest, calls_fit
from .prompts import MCQ_SYSTEM, MCQ_VERIFY_SYSTEM, mcq_prompt, mcq_verify_prompt
from .util import (
    bengalify, dhaka_time, extract_numbers, fold_number_words, group_figures, normalize_digits, normalize_text, one_of, stated_numbers, tokens,
    unify_digits,
)

log = logging.getLogger(__name__)

MAX_FACTS_FOR_MCQ = 30
ARTICLE_FACTS_PER_STORY = 3
GK_FACTS_PER_STORY = 2
# Ask for more candidates than needed; code keeps the best valid ones.
CANDIDATE_FACTOR = 3
# Questions from verified static GK (not the article) per edition.
MAX_GK_QUESTIONS = 2
# Bare-figure questions from the news (an amount, a count) per edition: BPSC
# asks some, but a quiz of three "how much" questions tests nothing durable.
MAX_NEWS_FIGURE_QUESTIONS = 1
# Spare candidates sent to the blind answer-key check, so some may fail it.
VERIFY_SPARE = 3
# A fact quizzed within this many days is not asked again (a GK question with
# the same answer and subject counts: enrichment.same_subject).
MCQ_MEMORY_DAYS = 30


def _nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text or "")


def _rx(pattern: str) -> re.Pattern[str]:
    # NFC on both sides: 'য়' typed as one code point or two must match.
    return re.compile(_nfc(pattern), re.I)


# Units/kinds that every option must share with the correct answer.
_UNITS = {
    "percent": _rx(r"শতাংশ|%|percent"),
    "crore": _rx(r"কোটি|crore"),
    "lakh": _rx(r"লাখ|লক্ষ|lakh"),
    "thousand": _rx(r"হাজার|thousand"),
    "billion": _rx(r"বিলিয়ন|billion"),
    "million": _rx(r"মিলিয়ন|million"),
    "dollar": _rx(r"ডলার|\$|dollar|usd"),
    "taka": _rx(r"টাকা|৳|\btk\b|taka"),
    # A Bengali suffix must end the word (\b fails after a vowel sign): '১ম',
    # '২য়', '৪র্থ', '১৩৪তম' are ordinals; '৪০০ মিলিয়ন', '৩ মাস', '৫০ মেগাওয়াট' are not.
    "ordinal": _rx(r"\d\s*(?:তম|ম|য়|র্থ)(?![ঀ-৿])|\d\s*(?:th|st|nd|rd)\b|তম(?![ঀ-৿])"),
    "day": _rx(r"দিন|\bdays?\b"),
    "km": _rx(r"কিলোমিটার|\bkm\b"),
    "mw": _rx(r"মেগাওয়াট|\bmw\b"),
}
_PURE_NUMBER = re.compile(r"[\d\s.,%৳$+\-–]+")
# The question must stand alone; it may not lean on "the article".
_BANNED_QUESTION = re.compile(
    r"প্রতিবেদন\s*অনুযায়ী|প্রতিবেদনটি|এই\s*প্রতিবেদন|উক্ত\s*প্রতিবেদন|প্রতিবেদনে\s*উল্লিখিত|খবর\s*অনুযায়ী|এই\s*খবর|খবরে\s*বলা"
    r"|খবরে\s*উল্লিখিত|সংবাদ\s*অনুযায়ী|নিবন্ধ|according to the (?:report|article|news)|this (?:report|article)",
    re.I,
)
# Words that carry no answer ("it is a ..."), ignored when checking whether
# the question already contains the answer.
_FILLER = {"এটি", "একটি", "এক", "হলো", "হল", "ও", "এবং", "একটা", "it", "is", "a", "an", "the", "of", "and"}
_BANNED_OPTION = re.compile(r"সবগুলো|সবকটি|কোনোটিই\s*নয়|কোনটিই\s*নয়|ওপরের সব|উপরের সব|all of the above|none of the above", re.I)
# Stem rules (audit of the first 46 delivered quizzes).
_YEAR = re.compile(r"(?<!\d)(1[6-9]\d\d|20\d\d)(?!\d)")
_BARE_YEAR = _rx(r"\s*(?:1[6-9]\d\d|20\d\d)\s*(?:সালে|সাল)?\s*")
_FOUNDING = _rx(r"প্রতিষ্ঠিত|প্রতিষ্ঠা|গঠিত|যাত্রা শুরু")
_VAGUE_STEM = _rx(r"সম্পর্কে\s*(?:নিচের\s*)?কোন(?:টি|\s*বছরটি)\s*সঠিক")
_RELATIVE = _rx(
    r"(?<![ঀ-৿])আজ(?:কের)?(?![ঀ-৿])|গতকাল|চলতি\s*(?:বছর|মাস|অর্থবছর)|গত\s*(?:মাস|বছর|সপ্তাহ)|(?<![ঀ-৿])এই?\s*বছর|সর্বশেষ"
    r"|(?<![ঀ-৿])আগের\s*(?:বছর|মাস)|(?<![ঀ-৿])আগামী\s*(?:দিন|সপ্তাহ|মাস|বছর|অর্থবছর)"
)
# (Not the Long March rocket or the July Charter: analysis.MARCH, analysis.JULY.)
_MONTH_NAMES = rf"জানুয়ারি|ফেব্রুয়ারি|{MARCH}|এপ্রিল|(?<![ঀ-৿])মে(?![ঀ-৿])|জুন|{JULY}|আগস্ট|সেপ্টেম্বর|অক্টোবর|নভেম্বর|ডিসেম্বর"
_QUARTER = QUARTER  # a quarter, not the word ("প্রান্তিক গোষ্ঠী" is not one)
_PERIOD = _rx(rf"{_MONTH_NAMES}|প্রান্তিক|ত্রৈমাসিক")
# A date answer ('১ ডিসেম্বর') is not a figure: its options are other dates.
_MONTH = _rx(_MONTH_NAMES)
_QUALIFIERS = tuple(_nfc(q) for q in ("প্রায়", "পর্যন্ত", "অন্তত", "সর্বোচ্চ", "মাত্র"))
# A number that names rather than measures ('অনুচ্ছেদ ২২', 'এমআরটি লাইন-৬',
# '১৫তম সংশোধনী', 'কপ২৯'): its neighbours need not lie within a factor of 3.
# Matched with ASCII digits, so 'কপ৩০' reads 'কপ30'.
_LABEL = _rx(
    r"অনুচ্ছেদ|(?<![ঀ-৿])ধারা|(?<![ঀ-৿])লাইন|সংশোধনী|তফসিল|অধ্যায়|নম্বর|সেকশন|(?<![ঀ-৿])কপ(?![ঀ-৿])"
    r"|\b(?:cop|article|section|line|amendment)(?![a-z])"
)
# A figure from the news is worth asking only as a headline indicator.
_INDICATOR = _rx(
    r"জিডিপি|প্রবৃদ্ধি|মূল্যস্ফীতি|রিজার্ভ|রেমিট্যান্স|রপ্তানি|আমদানি|বাজেট|রাজস্ব\s*(?:আয়|আদায়)|সূচক|অনুপাত"
    r"|হার(?![ঀ-৿])|জনসংখ্যা|মাথাপিছু|দারিদ্র্য"
)
_WORD_FIGURE = _rx(r"(?<![ঀ-৿])(?:এক|দুই|তিন|চার|পাঁচ|ছয়|সাত|আট|নয়|দশ)\s*(?:বছর|মাস|দিন|সপ্তাহ)")
# Not settled knowledge: proposals, drafts, claims, estimates, plans, meetings.
_TENTATIVE = _rx(r"প্রস্তাব|খসড়া|দাবি\s*কর|পারত|সম্ভাব্য|আশঙ্কা|হতে\s*পারে|পরিকল্পনা(?!\s*(?:কমিশন|মন্ত্র))|বৈঠক")
# Question-worthy kinds first: names and places, then laws and dates, then the rest, figures last.
_KIND_ORDER = {"name": 0, "institution": 0, "place": 0, "rank": 0, "law_policy": 1, "date": 1, "other": 2, "number": 3}


@dataclass
class McqOutcome:
    questions: list[dict] = field(default_factory=list)
    rejected: int = 0
    reasons: list[str] = field(default_factory=list)
    checked_by: str = ""  # provider of the answer-key check; "" = rules only
    check_rejected_all: bool = False  # the check ran and kept none of the shortlist


def quizzable(fact: str, published: str | None = None) -> bool:
    """An article fact a question may rest on: standalone, settled (not a
    proposal, claim, estimate or plan), not about a meeting, no relative time,
    and no month or quarter whose year is unknown: a stem needs the year, and
    only the publication month and the month before have a certain one
    (``analysis.implied_years``)."""
    text = _nfc(fact)
    if not standalone(text) or _TENTATIVE.search(text) or _RELATIVE.search(text):
        return False
    if _YEAR.search(normalize_digits(text)):
        return True
    # A quarter's year is never certain: October-December is reported in January.
    return not _QUARTER.search(text) and (not months_named(text) or bool(implied_years(text, published)))


def fact_key(fact: dict) -> dict:
    """What identifies a quizzed fact in state['mcq_history']: a GK item by
    its verified English answer and question words, a news fact by its text."""
    if fact.get("basis") == "gk" and fact.get("gk_question"):
        answers = fact.get("gk_answers") or [""]
        return {"a": answer_key(answers[-1] or answers[0]), "q": " ".join(tokens(fact["gk_question"]))}
    return {"f": normalize_text(fact.get("fact", ""))}


def _answer_in_fact(answer: str, text: str) -> bool:
    numbers = extract_numbers(answer)
    if numbers:
        return numbers <= extract_numbers(text)
    words = {t for t in tokens(answer) if t not in _FILLER and len(t) > 1}
    return bool(words) and words <= set(tokens(text))


def asked_before(fact: dict, history: list[dict] | tuple) -> bool:
    key = fact_key(fact)
    for h in history:
        if not isinstance(h, dict):
            continue
        if "f" in key and "f" in h and normalize_text(str(h["f"])) == key["f"]:
            return True
        if key.get("a") and h.get("a") == key["a"] and same_subject(fact["gk_question"], str(h.get("q", ""))):
            return True
        if isinstance(h.get("ans"), str):  # a quiz sent before keys were kept: same answer, and same story or subject
            if "a" in key:  # its stem may be vague ('বাংলাদেশ ব্যাংক সম্পর্কে নিচের কোনটি সঠিক?')
                same = h.get("story") == fact.get("story") or same_subject(fact["gk_question"], str(h.get("q", "")))
                if same and _matches_verified(h["ans"], fact.get("gk_answers") or []):
                    return True
            elif h.get("story") == fact.get("story") and _answer_in_fact(h["ans"], fact.get("fact", "")):
                return True
    return False


def recent_mcqs(state: dict, today: date, since: date | None = None) -> list[dict]:
    """Keys of MCQs delivered since ``since`` (default: the last
    MCQ_MEMORY_DAYS days). Quizzes delivered before the memory existed are
    read from the stored editions (kept 30 days), so it works from the first
    run; nothing is written for them."""
    cutoff = (since or today - timedelta(days=MCQ_MEMORY_DAYS)).isoformat()
    out = [h for h in state.get("mcq_history") or [] if isinstance(h, dict) and str(h.get("date", "")) >= cutoff]
    for ed in (state.get("editions") or {}).values():
        day = str(ed.get("edition_date") or ed.get("date") or "")[:10] if isinstance(ed, dict) else ""
        if not day or day < cutoff or ed.get("status") != "delivered":
            continue
        for q in list(ed.get("mcqs") or []) + list((ed.get("weekly") or {}).get("mcqs") or []):
            idx = q.get("answer_index") if isinstance(q, dict) else None
            if "key" not in q and isinstance(q.get("options"), list) and type(idx) is int and 0 <= idx < len(q["options"]):
                out.append({"date": day, "q": " ".join(tokens(str(q.get("question", "")))), "story": q.get("source_story", ""),
                            "ans": str(q["options"][q["answer_index"]])})
    return out


def record_mcqs(state: dict, day: str, questions: list[dict]) -> None:
    """Remember delivered MCQs for MCQ_MEMORY_DAYS days; called only after a
    delivery, so a dry run or an undelivered edition leaves no trace."""
    history = [h for h in state.get("mcq_history") or [] if isinstance(h, dict)]
    for q in questions:
        entry = {"date": day, **q["key"]} if isinstance(q.get("key"), dict) else None
        if entry and entry not in history:
            history.append(entry)
    cutoff = (date.fromisoformat(day) - timedelta(days=MCQ_MEMORY_DAYS)).isoformat()
    history = [h for h in history if str(h.get("date", "")) >= cutoff]
    if history or "mcq_history" in state:
        state["mcq_history"] = history


def interleave(per_story: list[list[dict]], limit: int = MAX_FACTS_FOR_MCQ) -> list[dict]:
    """Round-robin over stories, so no single story dominates; numbers the facts f1, f2, ..."""
    pool: list[dict] = []
    depth = 0
    while len(pool) < limit and any(depth < len(items) for items in per_story):
        for items in per_story:
            if depth < len(items) and len(pool) < limit:
                pool.append({"fact_id": f"f{len(pool) + 1}", **items[depth]})
        depth += 1
    return pool


def build_fact_pool(stories: list[dict], history: list[dict] | tuple = ()) -> list[dict]:
    """Facts the questions may use: per story its settled article facts
    (names, places and laws before figures; must-remember ones first within a
    kind) alternating with its verified static GK, which carries the exact
    question and answer the check verified. Facts quizzed recently
    (``history``, from state['mcq_history']) are left out."""
    per_story: list[list[dict]] = []
    for story in stories:
        note = story["analysis"]
        usable = sorted(
            (f for f in note["key_facts"] if quizzable(f["fact"], story.get("published_at"))),
            key=lambda f: (_KIND_ORDER.get(f.get("kind"), 2), not f.get("prelims")),
        )
        article = [{"fact": f["fact"], "evidence": f["evidence"], "basis": "article"} for f in usable[:ARTICLE_FACTS_PER_STORY]]
        local = dhaka_time(story.get("published_at"))
        gk = [
            {"fact": g["statement"], "evidence": g["statement"], "basis": "gk", "gk_question": g["question"],
             "gk_answers": [g["answer"], g.get("answer_en", "")]}
            for g in (note.get("static_gk") or [])[:GK_FACTS_PER_STORY]
            if g.get("statement") and g.get("question") and g.get("answer")
        ]
        base = {
            "story": note["headline_bn"],
            "subject": (note["categories"] or ["bangladesh_affairs"])[0],
            "event_id": story["event_id"],
            "url": story["primary_url"],
            "source_name": story["primary_source"],
            # The story's date in Bangladesh time: months and years count from it.
            "year": str(local.year) if local else "",
            "published": local.date().isoformat() if local else "",
        }
        ordered = []
        for i in range(max(len(article), len(gk))):
            ordered += article[i : i + 1] + gk[i : i + 1]
        per_story.append([{**base, **entry} for entry in ordered if not asked_before({**base, **entry}, history)])
    return interleave(per_story)


def _units(text: str) -> set[str]:
    text = _nfc(text)
    return {name for name, pat in _UNITS.items() if pat.search(text)}


def _has_digit(text: str) -> bool:
    return bool(re.search(r"\d", normalize_digits(text)))


def _is_date(text: str) -> bool:
    return _has_digit(text) and bool(_MONTH.search(_nfc(text)))


def _first_number(text: str) -> float:
    found = re.findall(r"\d+(?:\.\d+)?", fold_number_words(text).replace(",", ""))
    return float(found[0]) if found else 0.0


def _qualifiers(text: str) -> set[str]:
    text = _nfc(text)
    return {q for q in _QUALIFIERS if q in text}


def _years(text: str) -> set[int]:
    return {int(y) for y in _YEAR.findall(normalize_digits(text))}


def _is_label(question: str, correct: str) -> bool:
    return bool(_LABEL.search(normalize_digits(_nfc(f"{question} {correct}"))))


def _distractor_problem(correct: str, other: str, label: bool = False) -> str | None:
    """One distractor against a numeric answer: a number with the same units,
    qualifiers ('প্রায়', 'পর্যন্ত') and number style, within a factor of 3
    unless the number is a label (``label``: an article, a metro line)."""
    if not _has_digit(other):
        return "numeric answer but non-numeric options"
    if _units(other) != _units(correct):
        return "options mix units"
    if _qualifiers(other) != _qualifiers(correct) or ("দশমিক" in other) != ("দশমিক" in correct):
        return "options differ in qualifier or number style"
    answer, value = _first_number(correct), _first_number(other)
    # Within a factor of 3 ('৪৫.৮৫' among options for '১৩.৫' gives itself
    # away), with slack for small numbers ('১ম' to '৪র্থ').
    if not label and answer > 0 and not min(answer / 3, answer - 4) <= value <= max(answer * 3, answer + 4):
        return "a distractor is far outside the answer's range"
    return None


def option_problem(options: list[str], idx: int, question: str = "") -> str | None:
    """Options must be the same kind of thing as the correct answer."""
    correct = options[idx]
    others = [o for j, o in enumerate(options) if j != idx]
    if _is_date(correct):
        if not all(_is_date(o) for o in others):
            return "date answer but options that are not dates"
    elif _has_digit(correct):
        label = _is_label(question, correct)
        problem = next((p for p in (_distractor_problem(correct, o, label) for o in others) if p), None)
        if problem:
            return problem
        if len({frozenset(extract_numbers(o)) for o in options}) != 4:
            return "two options state the same figure"
    else:
        if any(_PURE_NUMBER.fullmatch(normalize_digits(o).strip()) for o in others):
            return "non-numeric answer but a bare number among the options"
        firsts = [tokens(o)[:1] for o in others]
        if firsts[0] and firsts[0] == firsts[1] == firsts[2] and tokens(correct)[:1] != firsts[0]:
            return "the distractors share a first word the answer lacks"
    if any(_BANNED_OPTION.search(o) for o in options):
        return "'all/none of the above' option"
    longest_other = max(len(o) for o in others)
    if len(correct) > 25 and len(correct) > 2 * longest_other:
        return "correct option much longer than the others"
    return None


def _year_window(question: str, answer: str, basis: str) -> int:
    """How far from a year answer another year could still be defended (signing
    vs entry into force, order vs effective date): two years for GK, one for a
    founding in the news, else none."""
    if not _years(answer) or _is_date(answer):  # dates differ by day and month, often in one year
        return 0
    return 2 if basis == "gk" else 1 if _FOUNDING.search(_nfc(f"{question} {answer}")) else 0


def _year_problem(question: str, options: list[str], idx: int, basis: str) -> str | None:
    window = _year_window(question, options[idx], basis)
    near = any(abs(y - a) <= window for j, o in enumerate(options) if j != idx for y in _years(o) for a in _years(options[idx]))
    return f"a distractor year within {window} of the answer" if window and near else None


def _years_further_off(question: str, options: list[str], idx: int, basis: str, published: str) -> list[str]:
    """Wrong years for a year answer, in its form, on both sides of it: as far
    away as the rule wants, by steps that differ from question to question,
    none still to come, and none before 1971 beside one since, which would
    give itself away for anything of Bangladesh's."""
    window = _year_window(question, options[idx], basis)
    form = normalize_digits(_nfc(options[idx]))
    if not window or not _BARE_YEAR.fullmatch(form):
        return []
    (year,), seed = _years(form), _seed(question)
    first, step = window + 1 + seed // 4 % 3, 2 + seed // 12 % 2
    latest = int(published[:4]) if published[:4].isdigit() else max(y for o in options for y in _years(o))
    years = [y for n in range(3) for y in (year - first - n * step, year + first + n * step)]
    return [bengalify(_YEAR.sub(str(y), form)) for y in years if (1971 if year >= 1971 else 1600) <= y <= latest]


def _mended(
    question: str, options: list[str], idx: int, basis: str, spare: list[str], published: str
) -> tuple[list[str], list[str]]:
    """The options and the spare ones left. A wrong figure that breaks a rule
    gives way to a spare one, or beside a year to one further off: models
    forget these rules every few days, and it cost a question each time."""
    answer = options[idx]
    if not _has_digit(answer) or _is_date(answer):
        return options, spare
    label = _is_label(question, answer)
    bad = [j for j, o in enumerate(options) if j != idx
           and (_distractor_problem(answer, o, label) or _year_problem(question, [answer, o], 0, basis))]
    if not bad:
        return options, spare
    taken = {frozenset(extract_numbers(o)) for o in [*spare, *(o for j, o in enumerate(options) if j not in bad)]}
    years = _years_further_off(question, options, idx, basis, published)
    left = [*spare, *(y for y in years if frozenset(extract_numbers(y)) not in taken)]
    if len(left) < len(bad):
        return options, spare
    out = list(options)
    for j in bad:
        out[j] = left.pop(0)
    return out, left


def _published(fact: dict) -> str:
    """The story's date ('2026-12-03'), or at least its year, as shown to the models."""
    return str(fact.get("published") or fact.get("year") or "")


def _support(fact: dict, question: str = "") -> set[str]:
    """Numbers a question may state: the fact, its evidence, the story's
    headline, and the year the story leaves implied (``analysis.implied_years``
    of the fact and the question together: the publication year, or for a
    month named without its year, that month's year when it is the
    publication month or the month before; December figures come out in
    January). No year is implied for any other month ("from January" in a
    December story may be next year), nor for a quarter."""
    found = stated_numbers(fact["fact"]) | stated_numbers(fact["evidence"]) | extract_numbers(fact.get("story", ""))
    text = f"{fact['fact']} {question}"
    if _QUARTER.search(_nfc(text)):
        return found
    if fact.get("published"):
        return found | implied_years(text, str(fact["published"]))
    year = str(fact.get("year") or "")
    return found | ({year} if year.isdigit() and not months_named(text) else set())


def stem_problem(question: str, options: list[str], fact: dict) -> str | None:
    """Rules for the question text: it states only what the fact states, in
    absolute time, and asks something exact."""
    text = _nfc(question)
    if not extract_numbers(text) <= _support(fact, text):
        return "stem states a number or year the fact does not"
    if _RELATIVE.search(text):
        return "stem uses relative time"
    # A month or quarter of the news needs its year; GK dates ('১৬ ডিসেম্বর') don't.
    if fact.get("basis") != "gk" and _PERIOD.search(text) and not _YEAR.search(normalize_digits(text)):
        return "stem names a month or quarter without its year"
    # ...and may not be dropped: 'মূল্যস্ফীতি কত শতাংশে নেমেছে?' means nothing a
    # week later. A date answer carries its own month.
    if fact.get("basis") != "gk" and _PERIOD.search(_nfc(fact["fact"])) and not _PERIOD.search(text) and not all(map(_is_date, options)):
        return "stem leaves out the month or quarter its fact states"
    if "বৈঠক" in text:
        return "question about a meeting"
    if _VAGUE_STEM.search(text) and all(_PURE_NUMBER.fullmatch(normalize_digits(o).strip()) for o in options):
        return "vague stem ('X সম্পর্কে কোনটি সঠিক?') with bare-number options"
    return None


def _is_figure(answer: str) -> bool:
    """A 'how much' answer: a number that is not an ordinal or a bare year, or
    a period in words ('চার বছর')."""
    text = normalize_digits(_nfc(answer))
    if _WORD_FIGURE.search(text):
        return True
    return _has_digit(text) and "ordinal" not in _units(text) and not _BARE_YEAR.fullmatch(text) and not _is_date(text)


def _over_precise(answer: str) -> bool:
    """An amount with more than three significant digits ('৬,২৭,৪০০ কোটি
    টাকা'): nobody memorises it. Percentages are printed with two decimals
    (inflation 10.87%), and ordinals and day counts are exact, so they pass."""
    if not _units(answer) - {"ordinal", "day", "percent"}:
        return False
    digits = [n.replace(".", "").strip("0") for n in extract_numbers(answer)]
    return max((len(d) for d in digits), default=0) > 3


def _matches_verified(option: str, answers: list[str]) -> bool:
    """The correct option states the verified answer ('১৯৭২' and '১৯৭২ সাল',
    'ওয়াশিংটন ডিসি' and 'ওয়াশিংটন, ডি.সি.')."""
    got = "".join(tokens(option))
    return any(v and (v in got or got in v) for v in ("".join(tokens(a)) for a in answers if isinstance(a, str)))


def _explanation(item: dict, fact: dict) -> str:
    """The model's one-line explanation if it is grounded in the fact, else the
    fact itself. A GK item always shows the verified statement."""
    text = unify_digits(clean_model_text(item.get("explanation"), 300))
    if (fact.get("basis") == "gk" or not text or not extract_numbers(text) <= _support(fact, text) or _RELATIVE.search(_nfc(text))
            or mixed_words(text)):
        return group_figures(fact["fact"])
    return group_figures(text)


def _source_note(q: dict) -> str:
    return " — সাধারণ জ্ঞান, প্রতিবেদনের বাইরে" if q.get("basis") == "gk" else f" — সূত্র: {q.get('source_name') or 'প্রতিবেদন'}"


def explanation_with_source(q: dict, limit: int | None = None) -> str:
    """The explanation and where it comes from, for places without a source
    line (quiz polls, the weekly revision); the explanation is shortened, never
    the source, to fit ``limit``."""
    note, text = _source_note(q), q.get("explanation") or ""
    if limit and len(text) + len(note) > limit:
        text = text[: max(0, limit - len(note) - 1)].rsplit(" ", 1)[0] + "…"
    return text + note if text else note.removeprefix(" — ")


def _extra_distractors(raw: object, question: str, options: list[str], idx: int, basis: str) -> list[str]:
    """Up to two more figures the model offered for a numeric answer, each held
    to the distractor rules, so the answer can sit at any rank."""
    if not isinstance(raw, list) or not _has_digit(options[idx]) or _is_date(options[idx]):
        return []
    seen = {normalize_text(o) for o in options}
    numbers = {frozenset(extract_numbers(o)) for o in options}
    label = _is_label(question, options[idx])
    out = []
    for value in raw[:2]:
        extra = bengalify(clean_model_text(value, 150)) if isinstance(value, str) else ""
        if (
            extra and normalize_text(extra) not in seen and frozenset(extract_numbers(extra)) not in numbers
            and not _distractor_problem(options[idx], extra, label) and not _BANNED_OPTION.search(extra)
            and not _year_problem(question, [options[idx], extra], 0, basis)
        ):
            seen.add(normalize_text(extra))
            numbers.add(frozenset(extract_numbers(extra)))
            out.append(extra)
    return out


def _check_candidate(item: object, by_id: dict[str, dict]) -> tuple[dict | None, str | None]:
    """One candidate on its own: structure, wording, options, grounding."""
    if not isinstance(item, dict):
        return None, "not an object"
    fact = by_id.get(item.get("fact_id")) if isinstance(item.get("fact_id"), str) else None
    # Digits and groups as the options have them (bengalify), names and codes kept.
    question = group_figures(unify_digits(clean_model_text(item.get("question"), 300)))
    if fact is not None and fact.get("basis") == "gk":
        question = group_figures(unify_digits(clean_model_text(fact.get("gk_question"), 300)))  # the exact question the check verified
    options = item.get("options")
    idx = item.get("answer_index")
    if not question:
        return None, "empty question" if fact is None or fact.get("basis") != "gk" else "GK fact without its verified question"
    if not isinstance(options, list) or len(options) != 4 or not all(isinstance(o, str) for o in options):
        return None, "options must be exactly four strings"
    options = [bengalify(clean_model_text(o, 150)) for o in options]
    if any(not o for o in options) or len({normalize_text(o) for o in options}) != 4:
        return None, "options empty or duplicated"
    if isinstance(idx, bool) or not isinstance(idx, int) or not 0 <= idx <= 3:
        return None, "answer_index out of range"
    if fact is None:
        return None, "unknown fact_id"
    if any(mixed_words(t) for t in [question, *options]):
        return None, "a word mixes Bengali and English letters"
    basis = fact.get("basis", "article")
    answer = options[idx]
    if _BANNED_QUESTION.search(question):
        return None, "question leans on 'the report/news' instead of standing alone"
    problem = stem_problem(question, options, fact)
    if problem:
        return None, problem
    key = normalize_text(question)
    answer_key = normalize_text(answer)
    if len(answer_key) >= 3 and not _PURE_NUMBER.fullmatch(answer_key) and answer_key in key:
        return None, "question gives the answer away"
    if not _has_digit(answer):
        words = {t for t in tokens(answer) if t not in _FILLER and len(t) > 1}
        if words and words <= set(tokens(question)):
            return None, "answer is already in the question's wording"
    spare = _extra_distractors(item.get("extra_distractors"), question, options, idx, basis)
    options, spare = _mended(question, options, idx, basis, spare, _published(fact))
    problem = option_problem(options, idx, question) or _year_problem(question, options, idx, basis)
    if problem:
        return None, problem
    if not extract_numbers(answer) <= stated_numbers(fact["fact"]) | stated_numbers(fact["evidence"]):
        return None, "correct answer contains numbers not in the supporting fact"
    if basis == "gk" and not _matches_verified(answer, fact.get("gk_answers") or []):
        return None, "GK answer differs from the verified answer"
    figure = basis == "article" and _is_figure(answer)
    if figure and not _INDICATOR.search(_nfc(fact["fact"])):
        return None, "a figure that is not a headline indicator"
    if basis == "article" and _over_precise(answer):
        return None, "over-precise figure"
    arranged = arrange_options({"question": question, "options": options, "answer_index": idx}, spare)
    return {
        **arranged,
        "explanation": _explanation(item, fact),
        "subject": item.get("subject") if one_of(item.get("subject"), SUBJECTS) else fact["subject"],
        "fact_id": fact["fact_id"],
        "basis": basis,
        "source_event_id": fact["event_id"],
        # In the weekly revision the id above is a whole storyline's.
        **({"source_story_id": fact["story_id"]} if fact.get("story_id") else {}),
        "source_url": fact["url"],
        "source_name": fact["source_name"],
        "source_story": fact["story"],
        "key": fact_key(fact),
        "_key": key,
        "_figure": figure,
    }, None


def check_mcqs(raw: object, facts: list[dict]) -> tuple[list[dict], list[str]]:
    """Every candidate on its own; the valid ones in the model's order (best first)."""
    if isinstance(raw, list):
        raw = {"questions": raw}
    if not isinstance(raw, dict) or not isinstance(raw.get("questions"), list):
        raise InvalidResponseError("MCQ response lacks a 'questions' list")
    by_id = {f["fact_id"]: f for f in facts}
    valid, reasons = [], []
    for item in raw["questions"]:
        candidate, reason = _check_candidate(item, by_id)
        if candidate is None:
            reasons.append(reason)
        else:
            valid.append(candidate)
    return valid, reasons


def select_mcqs(
    valid: list[dict], count: int, story_cap: int, max_gk: int = MAX_GK_QUESTIONS, max_figures: int = MAX_NEWS_FIGURE_QUESTIONS
) -> tuple[list[dict], list[str]]:
    """Up to ``count`` valid candidates in the model's order: one fact and one
    question each, at most ``story_cap`` per story, ``max_gk`` from static GK
    and ``max_figures`` that ask for a bare figure from the news. If no GK
    question got in, the weakest pick gives way to the best GK question that
    fits, so GK never takes a story's slot from a stronger news question."""

    def blocked(c: dict, chosen: list[dict]) -> str | None:
        if any(x["fact_id"] == c["fact_id"] for x in chosen):
            return "fact already used"
        if any(x["_key"] == c["_key"] for x in chosen):
            return "duplicate question"
        if sum(x["source_event_id"] == c["source_event_id"] for x in chosen) >= story_cap:
            return "story already has a question"
        if c["basis"] == "gk" and sum(x["basis"] == "gk" for x in chosen) >= max_gk:
            return "enough background-knowledge questions"
        if c["_figure"] and sum(x["_figure"] for x in chosen) >= max_figures:
            return "enough 'how much' questions from the news"
        return None

    picked: list[int] = []
    skipped: dict[int, str] = {}
    for i, c in enumerate(valid):
        if len(picked) >= count:
            break
        reason = blocked(c, [valid[j] for j in picked])
        if reason:
            skipped[i] = reason
        else:
            picked.append(i)
    if count > 0 and max_gk > 0 and len(picked) == count and not any(valid[j]["basis"] == "gk" for j in picked):
        rest = picked[:-1]
        for i, c in enumerate(valid):
            if c["basis"] == "gk" and not blocked(c, [valid[j] for j in rest]):
                skipped.pop(i, None)
                skipped[picked[-1]] = "gave way to a background-knowledge question"
                picked = rest + [i]
                break
    return [valid[j] for j in sorted(picked)], list(skipped.values())


def _largest_pick(
    valid: list[dict], count: int, story_cap: int, max_gk: int, max_figures: int
) -> tuple[list[dict], list[str]]:
    """select_mcqs, or, when its pass in order comes up short, the largest set
    the same caps allow (the earliest such set, one with a GK question if
    any): a story's spare question is often usable only in place of its
    first. For the answer-key check's few survivors (at most count +
    VERIFY_SPARE)."""
    chosen, skipped = select_mcqs(valid, count, story_cap, max_gk, max_figures)
    for k in range(min(count, len(valid)), len(chosen), -1):
        fits = [list(c) for c in itertools.combinations(valid, k)
                if len(select_mcqs(list(c), k, story_cap, max_gk, max_figures)[0]) == k]
        if fits:
            best = next((c for c in fits if any(x["basis"] == "gk" for x in c)), fits[0]) if max_gk > 0 else fits[0]
            return best, ["left out to fit the caps" for c in valid if all(c is not x for x in best)]
    return chosen, skipped


def _shortlist(valid: list[dict], count: int, story_cap: int, max_gk: int, max_figures: int) -> list[dict]:
    """What the answer-key check sees: count + VERIFY_SPARE questions, spares
    in case it rejects one. First a quiz under the real caps (one question
    per story), then spares: a GK and a figure question more and a story's
    second question in the slots left: a story's GK question must not leave
    its news question out, nor second questions leave a story out. The final
    pick applies the real caps."""
    n = count + VERIFY_SPARE
    # The first pass is a quiz the real caps allow (a story's only slot never
    # goes to a second figure or one GK question too many); the spares come after.
    first, _ = select_mcqs(valid, n, story_cap, max_gk, max_figures)
    more, _ = select_mcqs(first + [c for c in valid if all(c is not x for x in first)], n, story_cap + 1, max_gk + 1, max_figures + 1)
    return first + [c for c in more if all(c is not x for x in first)][: n - len(first)]


def _story_cap(facts: list[dict], count: int) -> int:
    return 1 if len({f["event_id"] for f in facts}) >= count else 2


def _public(chosen: list[dict]) -> list[dict]:
    return [{k: v for k, v in c.items() if not k.startswith("_")} for c in chosen]


def validate_mcqs(
    raw: object, facts: list[dict], count: int, max_gk: int = MAX_GK_QUESTIONS, max_figures: int = MAX_NEWS_FIGURE_QUESTIONS
) -> McqOutcome:
    """Check every candidate, then pick up to ``count`` (see :func:`select_mcqs`)."""
    valid, reasons = check_mcqs(raw, facts)
    chosen, skipped = select_mcqs(valid, count, _story_cap(facts, count), max_gk, max_figures)
    reasons += skipped
    return McqOutcome(questions=_public(chosen), rejected=len(reasons), reasons=reasons)


def _index(value: object) -> int | None:
    """An option index from a model reply: an int, or digits in a string."""
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, str) and value.strip().isdecimal() and len(value.strip()) <= 6:  # not '²', which int() refuses
        return int(value.strip())
    return None


_LIST_TEXT = re.compile(r"\s*(?:\[\s*(?:\d+(?:\s*,\s*\d+)*)?\s*\]|\d+(?:\s*,\s*\d+)*)\s*")  # '[০, ১]' too


def _option_at(options: list, text: object) -> int | None:
    """The option a reply names by its text (copied, give or take case, digits,
    spacing and a final full stop); None if it names none."""
    key = normalize_text(text).strip(" ।.") if isinstance(text, str) else ""
    hits = [j for j, o in enumerate(options) if key and normalize_text(str(o)).strip(" ।.") == key]
    return hits[0] if len(hits) == 1 else None


def _indices(value: object, options: list | tuple = (), shift: int = 0) -> set[int] | None:
    """The 'defensible' options: indices (a list, one bare index, or a list
    written as a string, "[0, 2]") counted from ``shift``, or option texts;
    None if unreadable."""
    if isinstance(value, str) and _LIST_TEXT.fullmatch(value):
        value = re.findall(r"\d+", value)
    found = set()
    for v in value if isinstance(value, list) else [value]:
        index = _index(v)
        at = _option_at(list(options), v) if isinstance(v, str) else None
        if at is not None and (index is None or index > len(options)):  # '১৯৭১' is an option, not an index
            found.add(at)
        elif index is None:
            return None
        else:
            found.add(index - shift)
    return found


def _flag(value: object) -> bool | None:
    """A yes/no from a model reply: true/false, or the same as a string."""
    if isinstance(value, bool):
        return value
    if isinstance(value, str) and value.strip().lower() in ("true", "false"):
        return value.strip().lower() == "true"
    return None


def _counted_from_one(usable: dict[int, dict], candidates: list[dict]) -> bool:
    """Whether a reply that does not copy the options' text counts them from
    1: never with a 0 in it; always with a 4 (there are four options); else
    when read from 1 it agrees with at least two keys, and with more of them
    than read from 0 (a reply from 1 with no 4 once emptied the quiz)."""
    seen = _indices_seen(usable)
    if 0 in seen:
        return False
    if 4 in seen:
        return True
    return _agree(usable, candidates, 1) >= 2 and _agree(usable, candidates, 1) > _agree(usable, candidates, 0)


def _indices_seen(usable: dict[int, dict]) -> set:
    """Every index a reply writes, in answer_index and in 'defensible'."""
    seen = {_index(a.get("answer_index")) for a in usable.values()}
    return seen | {d for a in usable.values() for d in (_indices(a.get("defensible")) or ())}


def _agree(usable: dict[int, dict], candidates: list[dict], shift: int) -> int:
    """How many answers mark the key when their indices count from ``shift``."""
    return sum(_index(a.get("answer_index")) is not None
               and _index(a.get("answer_index")) - shift == candidates[i - 1]["answer_index"] for i, a in usable.items())


def _defensible_shift(usable: dict[int, dict], candidates: list[dict], shift: int) -> int:
    """The count 'defensible' uses: the indices' (``shift``), unless most
    answers that copy their option's text list that option counted from the
    other base (a reply may count answer_index from 1 and 'defensible' from 0)."""
    votes = [0, 0]
    for i, a in usable.items():
        at = _option_at(candidates[i - 1].get("options") or [], a.get("answer"))
        listed = _indices(a.get("defensible")) if a.get("defensible") is not None else None
        if at is None or not listed or (at in listed) == (at + 1 in listed):
            continue
        votes[at + 1 in listed] += 1
    return shift if votes[0] == votes[1] else int(votes[1] > votes[0])


_REPLY_FIELDS = ("answer_index", "answer", "defensible", "sure", "supported")


def _stated(a: dict) -> tuple:
    """What an answer states, field by field (_REPLY_FIELDS; None where it
    says nothing): the option, its text, the defensible set (or the value
    as written when unreadable) and the two flags."""
    d = a.get("defensible")
    defensible = None if d is None else frozenset(x) if (x := _indices(d)) is not None else repr(d)
    text = normalize_text(str(a.get("answer") or "")).strip(" ।.") or None
    return (_index(a.get("answer_index")), text, defensible, _flag(a.get("sure")), _flag(a.get("supported")))


def _one_answer(got: list[dict]) -> dict | None:
    """An id's answer from its copies: None when two of them state different
    things (another option, text, set or verdict); a field a copy leaves out
    agrees with any, and the answer has every field some copy states."""
    stated = [_stated(a) for a in got]
    answer = {}
    for k, key in enumerate(_REPLY_FIELDS):
        said = [(s[k], a.get(key)) for s, a in zip(stated, got) if s[k] is not None]
        if len({value for value, _raw in said}) > 1:
            return None
        if said:
            answer[key] = said[0][1]
    return answer


def verify_mcqs(raw: object, candidates: list[dict]) -> tuple[list[dict], list[str]]:
    """Keep candidates the blind reviewer keys the same way, with no other
    option defensible, not unsupported, and sure.

    The reply copies the marked option's text ('answer'): that settles whether
    its indices count from 0 or from 1, and names the option even when the
    index is off. Other format slips are read as meant: ids '1' for 'q1',
    indices as strings or counted from 1 (see _counted_from_one), one bare
    index or option texts for 'defensible', [] there for "only the key",
    'supported' left out; an unreadable 'defensible' leaves it to 'sure'. An
    id answered twice, differently, counts as no answer. A reply that answers
    none of the shortlist raises InvalidResponseError, so the rule-checked
    questions ship instead of none."""
    if isinstance(raw, list):
        raw = {"answers": raw}
    if not isinstance(raw, dict) or not isinstance(raw.get("answers"), list):
        raise InvalidResponseError("MCQ check lacks an 'answers' list")
    replies: dict[int, list[dict]] = {}
    for a in raw["answers"]:
        number = re.fullmatch(r"\s*[qQ]?\s*(\d{1,6})\s*", str(a.get("id", ""))) if isinstance(a, dict) else None
        if number and 1 <= int(number.group(1)) <= len(candidates):
            i = int(number.group(1))
            if _index(a.get("answer_index")) is not None or _option_at(candidates[i - 1].get("options") or [], a.get("answer")) is not None:
                replies.setdefault(i, []).append(a)
    if not replies:
        raise InvalidResponseError("MCQ check answered none of the shortlisted questions")
    usable = {i: answer for i, got in replies.items() if (answer := _one_answer(got)) is not None}
    if not usable:
        raise InvalidResponseError("MCQ check answered every shortlisted question more than once, differently")
    # The copied text against the index: +1 throughout means counted from 1.
    # Two copied texts settle it. One saying +1 does too, unless the reply has
    # a 0, or has no 4 and the other answers mark their keys read from 0 (they
    # may be paraphrased); its 'defensible' may count from the other base.
    matched = [_index(a.get("answer_index")) - at for i, a in usable.items()
               if _index(a.get("answer_index")) is not None
               and (at := _option_at(candidates[i - 1].get("options") or [], a.get("answer"))) is not None]
    offsets = set(matched)
    if len(matched) >= 2 and offsets in ({0}, {1}):
        shift = offsets.pop()
    elif len(matched) == 1 and offsets == {1}:
        seen, from_zero = _indices_seen(usable), _agree(usable, candidates, 0)
        shift = 0 if 0 in seen or (4 not in seen and from_zero >= 2 and from_zero > _agree(usable, candidates, 1)) else 1
    else:
        shift = 1 if _counted_from_one(usable, candidates) else 0
    defensible_shift = _defensible_shift(usable, candidates, shift)
    kept, reasons = [], []
    for i, c in enumerate(candidates, start=1):
        got = usable.get(i)
        if got is None:
            reasons.append("answer-key check gave conflicting answers" if i in replies else "answer-key check gave no answer")
            continue
        options = c.get("options") or []
        at = _option_at(options, got.get("answer"))
        marked = at if at is not None else _index(got.get("answer_index")) - shift
        defensible = None if got.get("defensible") is None else _indices(got.get("defensible"), options, defensible_shift)
        if defensible is None:  # left out or unreadable: 'sure' says whether one option alone is defensible
            defensible = {marked}
        if marked != c["answer_index"]:
            reasons.append("answer-key check marked another option")
        elif defensible - {marked}:
            reasons.append("answer-key check: another option is defensible")
        elif _flag(got.get("supported")) is False or _flag(got.get("sure")) is not True:
            reasons.append("answer-key check: unsupported or unsure")
        else:
            kept.append(c)
    return kept, reasons


def _check_fits(client: LLMClient, prefer: str, reserve: int) -> bool:
    """Whether the answer-key check fits the budget. When it would run on the
    main model, ``reserve`` main-model calls must be left after it for later
    work (the weekly quiz); on a separate check model it costs the main model
    nothing."""
    pick = getattr(client, "provider_for", None)
    on_main = pick is None or pick(prefer) == pick("")
    return calls_fit(client, own=reserve if on_main else 0, checks=1, prefer=prefer)


def _blind_check(
    client: LLMClient, shortlist: list[dict], facts: list[dict], prefer: str, reserve: int = 0,
) -> tuple[list[dict], list[str]] | None:
    """The answer-key check of the shortlist, or None when it cannot run (no
    budget or quota, a model error): the deterministic rules then decide."""
    if not shortlist:
        return [], []
    if getattr(client, "quota_exhausted", False) or not _check_fits(client, prefer, reserve):
        log.warning("MCQ answer-key check skipped: no model budget left; shipping the rule-checked questions")
        return None
    by_id = {f["fact_id"]: f for f in facts}
    items = []
    for i, c in enumerate(shortlist, start=1):
        entry = {"id": f"q{i}", "question": c["question"], "options": c["options"]}
        if c["basis"] == "article":  # GK is judged from the reviewer's own knowledge
            fact = by_id[c["fact_id"]]
            # The headline and date support a name or a month's year the fact leaves out.
            entry.update(fact=fact["fact"], headline=fact["story"], published=_published(fact))
        items.append(entry)
    request = LLMRequest(task="mcq_check", system=MCQ_VERIFY_SYSTEM, prompt=mcq_verify_prompt(items), payload={"items": items},
                         prefer_provider=prefer, keep_calls=reserve)
    try:
        return verify_mcqs(client.generate_json(request), shortlist)
    except LLMError as exc:
        log.warning("MCQ answer-key check skipped (%s: %s); shipping the rule-checked questions", type(exc).__name__, exc)
        return None


def generate_mcqs(
    client: LLMClient, stories: list[dict], count: int, history: list[dict] | tuple = (), prefer: str = "", reserve: int = 0,
) -> McqOutcome:
    return generate_mcqs_from_pool(client, build_fact_pool(stories, history), count, prefer=prefer, reserve=reserve)


def generate_mcqs_from_pool(
    client: LLMClient, facts: list[dict], count: int, max_gk: int = MAX_GK_QUESTIONS,
    max_figures: int = MAX_NEWS_FIGURE_QUESTIONS, prefer: str = "", reserve: int = 0,
) -> McqOutcome:
    """Write candidates, keep the valid ones, send the best ``count`` plus
    VERIFY_SPARE to the blind answer-key check and pick ``count`` of those
    that pass. Without the check, the best valid ``count`` go out. The check
    is skipped rather than take one of ``reserve`` main-model calls kept for
    later work."""
    if not facts or count <= 0:
        return McqOutcome(reasons=["No verified facts available for questions"])
    model_facts = []
    for f in facts:
        shown = {k: f[k] for k in ("fact_id", "story", "fact", "evidence", "basis", "subject")}
        if f.get("gk_question"):
            shown.update(question=f["gk_question"], answer=f["gk_answers"][0])
        else:  # dates a month the fact gives without its year
            shown["published"] = _published(f)
        model_facts.append(shown)
    wanted = min(count * CANDIDATE_FACTOR, 24)
    request = LLMRequest(
        task="mcq",
        system=MCQ_SYSTEM,
        prompt=mcq_prompt(model_facts, wanted, count),
        payload={"facts": model_facts, "count": wanted},
    )
    valid, reasons = check_mcqs(client.generate_json(request), facts)
    cap = _story_cap(facts, count)
    shortlist = _shortlist(valid, count, cap, max_gk, max_figures)
    checked = _blind_check(client, shortlist, facts, prefer, reserve)
    checked_by = ""
    rejected_all = False
    if checked is not None:
        valid, failed = checked
        reasons += failed
        checked_by = getattr(client, "last_provider", "") if shortlist else ""
        rejected_all = bool(shortlist) and not valid
        if rejected_all:
            log.warning("MCQ answer-key check (%s) rejected all %d shortlisted questions: %s",
                        checked_by or "?", len(shortlist), "; ".join(sorted(set(failed))))
    pick = _largest_pick if checked is not None else select_mcqs  # the search only over the check's few survivors
    chosen, skipped = pick(valid, count, cap, max_gk, max_figures)
    if cap == 1 and len(chosen) < count:
        # One question per story came up short (ten storylines for ten weekly
        # questions leave no slack): a story's second question fills the gap.
        more, more_skipped = select_mcqs(chosen + [c for c in valid if all(c is not x for x in chosen)], count, 2, max_gk, max_figures)
        if len(more) > len(chosen):
            chosen, skipped = more, more_skipped
    reasons += skipped
    outcome = McqOutcome(questions=_public(chosen), rejected=len(reasons), reasons=reasons, checked_by=checked_by,
                         check_rejected_all=rejected_all)
    if outcome.rejected:
        log.warning("Rejected %d MCQ candidates: %s", outcome.rejected, "; ".join(outcome.reasons[:6]))
    return outcome


def _seed(question: str) -> int:
    return int(hashlib.sha256(question.encode("utf-8")).hexdigest(), 16)


def arrange_options(q: dict, extra: list[str] | tuple = ()) -> dict:
    """Models put the right answer first, and sorted figures put it in the
    middle. Numeric options go in ascending order, as in printed papers, with
    the answer at a rank fixed by a hash of the question (using the model's
    extra distractors when the first three don't allow that rank); other
    options get a stable shuffle seeded by the question. A re-render never
    moves the answer."""
    options, idx = q["options"], q["answer_index"]
    correct = options[idx]
    seed = _seed(q["question"])
    if all(_has_digit(o) for o in options) and not _is_date(correct):
        original = [o for j, o in enumerate(options) if j != idx]
        value = _first_number(correct)
        pool = original + list(extra)
        below = sorted((o for o in pool if _first_number(o) < value), key=_first_number, reverse=True)  # nearest first
        above = sorted((o for o in pool if _first_number(o) > value), key=_first_number)
        wanted = seed % 4
        chosen = original
        for rank in sorted(range(4), key=lambda r: abs(r - wanted)):
            if len(below) >= rank and len(above) >= 3 - rank:
                chosen = below[:rank] + above[: 3 - rank]
                break
        arranged = sorted([correct, *chosen], key=_first_number)
    else:
        arranged = list(options)
        random.Random(seed >> (256 - 48)).shuffle(arranged)
    q["options"] = arranged
    q["answer_index"] = arranged.index(correct)
    return q


def as_quiz_poll(q: dict, number: int) -> dict | None:
    """An MCQ as a Telegram quiz poll, or None if it doesn't fit Telegram's
    limits (question 300, options 100, explanation 200 characters)."""
    from .render import bn_num

    question = f"প্রশ্ন {bn_num(number)}. {q['question']}"
    if len(question) > 300 or any(len(o) > 100 for o in q["options"]):
        return None
    return {"question": question, "options": list(q["options"]), "correct_option_id": q["answer_index"],
            "explanation": explanation_with_source(q, 200)}
