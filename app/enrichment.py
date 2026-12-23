"""Related static general knowledge ("প্রাসঙ্গিক সাধারণ জ্ঞান") for sent stories.

This is NOT taken from the article. BCS candidates need each news item tied
to the textbook facts BPSC actually asks (which amendment introduced a system,
when an organisation was founded, where it is headquartered, what the criteria
of a UN process are). The facts come from the model's general knowledge, so:

1. One batched call proposes at most ``MAX_PER_STORY`` short, durable facts
   per story, each with a question and a short answer (Bengali + English).
   Code rules (:func:`static_problem`) drop what is not a durable textbook
   fact: office-holders, plans and schedules, rankings, measured lengths and
   populations, recent years, vague links, trivia and repeats.
2. A second, *blind* call answers every question without seeing the claimed
   answer, on a second model when one is configured (``llm.check_provider``).
   Code compares the two: numbers must match exactly, names must agree.
   Anything that disagrees, that the checker is unsure of, calls not static,
   or for which sources print another value is dropped.
3. A third call audits the exact sentences that survived, read literally and
   in full next to the story's facts: the blind check sees only the question,
   so a garbled or half-true sentence passes it. Only sentences judged true,
   static, uncontested and neither restating nor contradicting the story are
   kept. If the audit cannot run, the survivors are dropped too: an empty
   section is fine; a wrong fact is not.
4. Survivors are shown under their own label (AI general knowledge, not from
   the article) and never mixed with article-derived facts. Stored items are
   re-checked with :func:`gk_problem` whenever they go out again (weekly
   revision, monthly PDF, a story re-used from an earlier run), so a rule or
   retraction added later also cleans what was sent before it.
"""

from __future__ import annotations

import logging
import re
import unicodedata
from dataclasses import dataclass, field
from datetime import date

from .analysis import months_named
from .deduplicator import distinctive_numbers
from .grounding import clean_model_text, mixed_words
from .llm import CallsKeptError, InvalidResponseError, LLMClient, LLMError, LLMRequest, calls_fit
from .prompts import GK_AUDIT_SYSTEM, GK_SYSTEM, GK_VERIFY_SYSTEM, gk_audit_prompt, gk_prompt, gk_verify_prompt
from .util import extract_numbers, jaccard, normalize_digits, normalize_text, one_of, stated_numbers, tokens, words_to_digits

log = logging.getLogger(__name__)

MAX_PER_STORY = 3
MAX_ITEMS = 24
MAX_AVOID = 40  # already-sent statements listed in the prompt
MEMORY_DAYS = 30  # how far back the repeat rule and the "already sent" list look
KINDS = ("year", "number", "name", "place", "institution", "law", "other")
# Two items with the same answer are one fact when their subjects (the
# question without its template: 'কোন সালে প্রতিষ্ঠিত হয়?', 'সদর দপ্তর
# কোথায়?', 'সম্পর্কে কোনটি সঠিক?') share half their words. Used by the
# 30-day repeat rule here and by the quiz memory. On the 140 audited items
# this flags every true repeat the full-question overlap did, and separates
# what that overlap merged: UN, UNESCO and IMF (1945), the WHO, WTO and ILO
# headquarters (Geneva), Janata Bank and Bangladesh Bank (Dhaka), UN and UNGA.
REPEAT_JACCARD = 0.5
_TEMPLATE_WORDS = frozenset(
    normalize_text(w) for w in (
        "কোন", "কোনটি", "কী", "কি", "কত", "কতটি", "কোথায়", "কবে", "কে", "কার", "সালে", "সাল", "হয়", "হয়েছে",
        "হয়েছিল", "ছিল", "আছে", "অবস্থিত", "এর", "ও", "এবং", "বা", "বছর", "বছরে", "নাম", "সম্পর্কে", "নিচের", "সঠিক",
        "বছরটি", "তথ্য", "অনুযায়ী", "তারিখে", "প্রতি", "শহরে", "প্রতিষ্ঠিত", "প্রতিষ্ঠা", "গঠিত", "গৃহীত", "প্রণীত",
        "পালিত", "শুরু", "লাভ", "করে", "সদর", "দপ্তর", "প্রধান", "কার্যালয়", "পূর্ণরূপ", "সংক্ষিপ্ত", "রূপ", "সংক্ষেপে",
        "বলা", "বিশ্ব", "সংস্থা", "সংস্থার", "সংস্থাটি",
    )
)


def _nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text or "")


def _rx(pattern: str) -> re.Pattern[str]:
    # Pattern and text are both compared in NFC: 'য়' typed as one code point
    # or two must match either way (the hedge list once missed 'প্রায়').
    return re.compile(_nfc(pattern), re.I)


# Hedged statements are not facts worth memorising.
HEDGES = tuple(_nfc(h) for h in ("সম্ভবত", "সম্ভাব্য", "ধারণা করা", "মনে করা হয়", "আনুমানিক", "প্রায়", "বলে জানা"))
_HEDGES_EN = re.compile(r"\b(probably|approximately|around|about|roughly|believed|reportedly)\b", re.I)
# Not durable textbook facts. From an audit of the 140 items sent in Nov-Dec
# 2026: these catch the three wrong items, the office-holders, plans and most
# trivia without dropping a correct item that was not a repeat. A name with
# 'পরিকল্পনা' (পরিকল্পনা কমিশন, প্রথম পঞ্চবার্ষিক পরিকল্পনা) and a treaty's
# goal ('প্যারিস চুক্তির লক্ষ্য') are static; a target or deadline is not.
_TIME = _rx(
    r"কথা রয়েছে|(?<!পঞ্চবার্ষিক )পরিকল্পনা(?!\s*(?:কমিশন|মন্ত্র|বিভাগ))|(?<!উন্নয়ন )লক্ষ্যমাত্রা|লক্ষ্য\s*নির্ধারণ"
    r"|লক্ষ্য[^।]*সালের\s*মধ্যে|প্রস্তাবিত|নির্ধারিত|বর্তমান|সর্বশেষ|চলতি"
)
_OFFICE_Q = _rx(r"কোন পদে|পদে আছেন|কোন দেশের (?:প্রেসিডেন্ট|রাষ্ট্রপতি|প্রধানমন্ত্রী)")
_OFFICE_S = _rx(r"(?:প্রেসিডেন্ট|রাষ্ট্রপতি|প্রধানমন্ত্রী|হাইকমিশনার|মহাসচিব|গভর্নর|চেয়ারম্যান|সভাপতি)\s*।?\s*$")
_RANKED = _rx(r"সূচক|র[‌‍]?্যাঙ্ক|শ্রেণিতে|অবস্থানে")
_MEASURE = _rx(r"কিলোমিটার|কিমি|বর্গ|মিটার|জনসংখ্যা(?! তহবিল)|জনবহুল")
_VAGUE = _rx(r"সঙ্গে যুক্ত|সূচনা")
_MULTI = _rx(r"গুলোর একটি|একটি কী|কোন ধরনের")
_ABBR_Q = _rx(r"সংক্ষিপ্ত\s*রূপ|সংক্ষেপে|কী বলা হয়")
_ABBR_S = _rx(r"সংক্ষিপ্ত\s*রূপ|সংক্ষেপে|\S+কে\s+\S+\s+বলা\s+হয়")
_DHAKA_S = _rx(r"ঢাকা(?:য়|তে)?(?:\s*অবস্থিত)?(?:\s*।)?\s*$")
_TRIVIA = _rx(r"(?:বাংলাদেশের|যুক্তরাষ্ট্রের)\s*(?:ফেডারেল\s*)?রাজধানী|(?:মহাদেশের|এশিয়ার|ইউরোপের|আফ্রিকার|আমেরিকার) একটি")
_ACRONYM = re.compile(r"[A-Z]{2,8}")
_YEAR = re.compile(r"(?<!\d)(1[6-9]\d\d|20\d\d)(?!\d)")

# Sent items that an audit found wrong, garbled or contested and that no rule
# above catches. Wherever stored GK goes out again they are left out: an
# entry matches a statement that contains all of its parts (normalised text).
# Add distinctive parts to retract another item.
RETRACTED = tuple(
    tuple(normalize_text(p) for p in parts)
    for parts in (
        ("রোহিঙ্গাদের বিষয়ে জাতিসংঘ সাধারণ পরিষদ",),  # garbled: the UNGA (1945) was not formed "about the Rohingya"
        ("আন্তর্জাতিক আদালতের প্রধান বিচারিক সংস্থা",),  # garbled and circular
        ("শিল্পঋণের সর্বোচ্চ সীমা",),  # garbled: its question asked something else
        ("জেমস ওয়েব স্পেস টেলিস্কোপ নাসার",),  # incomplete: NASA with ESA and CSA
        ("বিশ্বব্যাংক ১৯৪৪ সালে প্রতিষ্ঠিত",),  # contested: agreed 1944 (Bretton Woods), established 1945
        # Contested, and the prompt says to skip it: the Bangladesh Bank Order
        # of 1972 took effect from 16 December 1971, as the bank itself states.
        ("বাংলাদেশ ব্যাংক", "১৯৭২", "প্রতিষ্ঠ"),
    )
)


@dataclass
class GkOutcome:
    items: dict[str, list[dict]] = field(default_factory=dict)  # event_id -> verified items
    proposed: int = 0
    rejected: list[str] = field(default_factory=list)
    # Which provider did each step (the run log notes a check on the proposer's model).
    proposed_by: str = ""
    checked_by: str = ""
    audited_by: str = ""


def _story_payload(stories: list[dict]) -> tuple[list[dict], dict[str, dict]]:
    shown, smap = [], {}
    for i, story in enumerate(stories, start=1):
        sid = f"s{i}"
        note = story["analysis"]
        smap[sid] = story
        shown.append(
            {
                "id": sid,
                "headline": note["headline_bn"],
                "syllabus": note.get("syllabus_label") or note.get("syllabus_topic") or "",
                "summary": note.get("what_happened", ""),
                "facts": [f["fact"] for f in note.get("key_facts", [])][:5],
            }
        )
    return shown, smap


def _contains(haystack: str, needle: str) -> bool:
    return bool(needle) and normalize_text(needle) in normalize_text(haystack)


def _states(statement: str, answer: str) -> bool:
    """The statement contains the answer, allowing Bengali case endings and
    punctuation ('জেনেভা' in 'জেনেভায়', 'ওয়াশিংটন ডিসি' in 'ওয়াশিংটন ডি.সি.-তে')."""
    if _contains(statement, answer):
        return True
    words = tokens(statement)
    joined = "".join(words)
    wanted = tokens(answer)
    return bool(wanted) and (all(any(w.startswith(t) for w in words) for t in wanted) or "".join(wanted) in joined)


def subject_words(question: str) -> set[str]:
    """What a GK question asks about: its words without the template, the
    genitive 'ের' dropped ('বাংলাদেশ ব্যাংকের সদর দপ্তর' -> বাংলাদেশ, ব্যাংক)."""
    return {w[:-2] if w.endswith("ের") and len(w) > 3 else w for w in tokens(question)} - _TEMPLATE_WORDS


def same_subject(question: str, other: str) -> bool:
    return jaccard(subject_words(question), subject_words(other)) >= REPEAT_JACCARD


def answer_key(answer: str) -> str:
    """An answer as compared across items ('Washington, D.C.' = 'Washington DC')."""
    return "".join(tokens(answer))


def static_problem(
    statement: str, question: str = "", answer_en: str = "", today: date | None = None, recent: list[tuple[str, str]] | tuple = ()
) -> str | None:
    """Why an item is not a durable textbook fact, or None. ``recent`` holds
    (answer_en, question) of items sent in the last 30 days. Works on the
    statement alone (digests keep only the sentence), with fewer checks."""
    st, q = _nfc(statement), _nfc(question)
    both = f"{st} {q}"
    if any(h in both for h in HEDGES) or _HEDGES_EN.search(both):
        return "hedged statement"
    if today and any(int(y) >= today.year - 2 for y in _YEAR.findall(normalize_digits(both))):
        return "recent year: news, not background"
    if _TIME.search(both):
        return "plan, schedule or current state"
    if _OFFICE_Q.search(q) or (_OFFICE_S.search(st) and "প্রথম" not in st):
        return "current office-holder"
    if _RANKED.search(both):
        return "ranking, index or category"
    if _MEASURE.search(both):
        return "length, area or population (official figures differ)"
    if _VAGUE.search(both):
        return "vague link, not a fact"
    if _MULTI.search(both):
        return "one of many, not a fact"
    answer = answer_en.strip().rstrip(".")
    if answer.lower() == "dhaka" or _DHAKA_S.search(st) or _TRIVIA.search(both):
        return "trivia (Dhaka, a capital everyone knows, a continent or region)"
    # With its question, an item is trivia only if it asks for the acronym
    # ('COP-এর পূর্ণরূপ কী?' is fine whatever the sentence says); a stored
    # sentence alone can't tell, so its wording decides.
    if (_ABBR_Q.search(q) and _ACRONYM.fullmatch(answer)) if q and answer else _ABBR_S.search(st):
        return "abbreviation of a name already written out"
    key = answer_key(answer)
    if key and any(key == answer_key(a) and same_subject(question, rq) for a, rq in recent):
        return "repeat of an item sent in the last 30 days"
    return None


def retracted(statement: str) -> bool:
    text = normalize_text(statement)
    return any(all(p in text for p in parts) for parts in RETRACTED)


def gk_problem(statement: object, today: date, question: str = "", answer_en: str = "") -> str | None:
    """The read-time check for stored GK about to go out again: today's rules
    plus the retraction list. Digests saved before questions were kept are
    checked on the sentence alone."""
    if not isinstance(statement, str) or not statement.strip():
        return "empty"
    if retracted(statement):
        return "retracted after an audit"
    return static_problem(statement, question or "", answer_en or "", today)


def validate_gk(
    raw: object, smap: dict[str, dict], today: date | None = None, recent: list[tuple[str, str]] | tuple = ()
) -> tuple[list[dict], list[str]]:
    """Shape and content rules for proposed items (before the blind check)."""
    if isinstance(raw, list):
        raw = {"items": raw}
    if not isinstance(raw, dict) or not isinstance(raw.get("items"), list):
        raise InvalidResponseError("Static GK response lacks an 'items' list")
    kept, reasons, seen = [], [], set()
    per_story: dict[str, int] = {}
    for item in raw["items"]:
        if len(kept) >= MAX_ITEMS:
            break
        if not isinstance(item, dict) or not one_of(item.get("story"), smap):
            reasons.append("unknown story")
            continue
        sid = item["story"]
        statement = clean_model_text(item.get("statement"), 240)
        question = clean_model_text(item.get("question"), 220)
        answer = clean_model_text(item.get("answer"), 80)
        answer_en = clean_model_text(item.get("answer_en"), 80)
        kind = item.get("kind") if one_of(item.get("kind"), KINDS) else "other"
        if not (statement and question and answer and answer_en):
            reasons.append("incomplete item")
            continue
        if any(mixed_words(t) for t in (statement, question, answer)):
            reasons.append("a word mixes Bengali and English letters")
            continue
        problem = "retracted after an audit" if retracted(statement) else static_problem(statement, question, answer_en, today, recent)
        if problem:
            reasons.append(problem)
            continue
        if not (_states(statement, answer) or (extract_numbers(answer) and extract_numbers(answer) <= stated_numbers(statement))):
            reasons.append("statement does not state the answer")
            continue
        if _contains(question, answer) and len(normalize_text(answer)) >= 3:
            reasons.append("question gives the answer away")
            continue
        note = smap[sid]["analysis"]
        article_figures = distinctive_numbers([f["fact"] for f in note.get("key_facts", [])] + [note.get("what_happened", "")])
        if distinctive_numbers([statement]) & article_figures:
            reasons.append("restates the article, not background")
            continue
        key = normalize_text(statement)
        if key in seen or per_story.get(sid, 0) >= MAX_PER_STORY:
            reasons.append("duplicate or too many for the story")
            continue
        seen.add(key)
        per_story[sid] = per_story.get(sid, 0) + 1
        kept.append({"story": sid, "statement": statement, "question": question, "answer": answer, "answer_en": answer_en, "kind": kind})
    return kept, reasons


_LATIN_WORD = re.compile(r"[a-z0-9]+")
_NAME_STOPWORDS = {"the", "of", "and", "a", "an", "in", "on", "for", "to", "at", "by", "de", "la"}


def _latin_tokens(text: str) -> set[str]:
    text = unicodedata.normalize("NFKD", text or "").encode("ascii", "ignore").decode().lower()
    return {t for t in _LATIN_WORD.findall(text) if t not in _NAME_STOPWORDS}


# Units carry no identity: "4,156 km" and "4156 kilometres" agree.
_UNIT_WORDS = {
    "km", "kilometre", "kilometres", "kilometer", "kilometers", "sq", "square", "mile", "miles", "metre", "metres",
    "meter", "meters", "percent", "per", "cent", "million", "billion", "crore", "lakh", "tk", "taka", "usd", "dollar",
    "dollars", "year", "years", "ad",
}


# One spelling for the same word ("Labor Act" is the Labour Act, "Art. 39" Article 39, "Dec 1" 1 December).
_SAME_WORD = {
    "labor": "labour", "art": "article", "sec": "section", "govt": "government", "jan": "january", "feb": "february",
    "mar": "march", "apr": "april", "jun": "june", "jul": "july", "aug": "august", "sep": "september",
    "sept": "september", "oct": "october", "nov": "november", "dec": "december",
}


def _name_words(text: str) -> set[str]:
    """The words of an answer that name something: no figures, ordinals or units."""
    return {_SAME_WORD.get(t, t) for t in _latin_tokens(text) if not any(c.isdigit() for c in t) and t not in _UNIT_WORDS}


def answers_agree(claimed_en: str, claimed_bn: str, independent: str) -> bool:
    """Do two short answers state the same fact? Numbers must match exactly
    (as a set, Bengali digits normalised), and with them any month or name
    ("5 July" is not "5 June", nor the Registration Act, 1908 the Code of
    Civil Procedure, 1908); names must share most words. A number may come in
    words ("Seventeenth" is "17th Amendment")."""
    claimed_en, independent = words_to_digits(claimed_en), words_to_digits(independent)
    claimed_numbers = extract_numbers(claimed_en) | extract_numbers(claimed_bn)
    got_numbers = extract_numbers(independent)
    if claimed_numbers or got_numbers:
        if claimed_numbers != got_numbers:
            return False
        a, b = _name_words(claimed_en), _name_words(independent)
        if a and b and not (a <= b or b <= a):
            return False
        ma, mb = months_named(claimed_bn), months_named(independent)
        return not (ma and mb and ma != mb)
    a, b = _latin_tokens(claimed_en), _latin_tokens(independent)
    if not a or not b:
        return normalize_text(claimed_bn) == normalize_text(independent)
    if a == b:
        return True
    # One-word answers (a city, a person's surname) may come back qualified
    # ("Geneva, Switzerland"). Multi-word names must match exactly: one word
    # tells ICC from ICJ and WHO from WMO.
    return len(a) == 1 and a <= b


def _alternatives(value: object) -> list[str]:
    values = value if isinstance(value, list) else [value] if isinstance(value, str) else []
    return [a for a in (clean_model_text(v, 80) for v in values) if a]


def verify_gk(raw: object, items: list[dict]) -> tuple[list[dict], list[str]]:
    """Keep items whose blind answer agrees and that the checker marks sure and
    static, with no other value commonly printed for the question."""
    if isinstance(raw, list):
        raw = {"answers": raw}
    if not isinstance(raw, dict) or not isinstance(raw.get("answers"), list):
        raise InvalidResponseError("Static GK check lacks an 'answers' list")
    answers = {}
    for a in raw["answers"]:
        if isinstance(a, dict) and isinstance(a.get("id"), str):
            answers[a["id"]] = a
    kept, reasons = [], []
    for i, item in enumerate(items, start=1):
        got = answers.get(f"g{i}")
        if got is None or got.get("sure") is not True:
            reasons.append("checker unsure")
            continue
        if got.get("static") is not True:
            reasons.append("checker: not static")
            continue
        independent = clean_model_text(got.get("answer_en"), 80)
        if not answers_agree(item["answer_en"], item["answer"], independent):
            reasons.append(f"checker disagrees ({item['answer_en']!r} vs {independent!r})")
            continue
        other = [a for a in _alternatives(got.get("alternatives")) if not answers_agree(item["answer_en"], item["answer"], a)]
        if other:
            reasons.append(f"sources print another value ({other[0]!r})")
            continue
        kept.append(item)
    return kept, reasons


def audit_gk(raw: object, items: list[dict]) -> tuple[list[dict], list[str]]:
    """Keep sentences the auditor judged true, static and uncontested, neither
    restating nor contradicting their story."""
    if isinstance(raw, list):
        raw = {"items": raw}
    if not isinstance(raw, dict) or not isinstance(raw.get("items"), list):
        raise InvalidResponseError("Static GK audit lacks an 'items' list")
    verdicts = {v["id"]: v for v in raw["items"] if isinstance(v, dict) and isinstance(v.get("id"), str)}
    kept, reasons = [], []
    for i, item in enumerate(items, start=1):
        v = verdicts.get(f"a{i}") or {}
        if v.get("verdict") not in ("true", True):
            reasons.append("audit: sentence not judged true")
        elif v.get("static") is not True:
            reasons.append("audit: not static")
        elif any(v.get(flag) is not False for flag in ("contested", "contradicts_story", "restates_story")):
            reasons.append("audit: contested, or restates or contradicts the story")
        else:
            kept.append(item)
    return kept, reasons


def _audit_request(shown: list[dict], items: list[dict], prefer: str, keep_calls: int = 0) -> LLMRequest:
    stories = {s["id"]: {"id": s["id"], "headline": s["headline"], "facts": s["facts"]} for s in shown}
    used = [stories[sid] for sid in dict.fromkeys(item["story"] for item in items)]
    statements = [{"id": f"a{i}", "story": item["story"], "statement": item["statement"]} for i, item in enumerate(items, start=1)]
    return LLMRequest(
        task="static_gk_audit", system=GK_AUDIT_SYSTEM, prompt=gk_audit_prompt(used, statements),
        payload={"stories": used, "statements": statements}, prefer_provider=prefer, keep_calls=keep_calls,
    )


def _gk_round(
    client: LLMClient, stories: list[dict], per_story: int, retry: bool, out: GkOutcome,
    today: date | None, recent: list[tuple[str, str]] | tuple, avoid: list[str], prefer: str, reserve: int = 0,
) -> None:
    """One propose + blind-check + audit round; kept items go into ``out``."""
    shown, smap = _story_payload(stories)
    raw = client.generate_json(
        LLMRequest(task="static_gk", system=GK_SYSTEM, prompt=gk_prompt(shown, per_story, retry, avoid), payload={"stories": shown})
    )
    out.proposed_by = getattr(client, "last_provider", "")
    proposed, reasons = validate_gk(raw, smap, today, recent)
    out.proposed += len(proposed)
    out.rejected.extend(reasons)
    if not proposed:
        return
    questions = [{"id": f"g{i}", "question": item["question"]} for i, item in enumerate(proposed, start=1)]
    # A check that falls back onto the main model leaves it the quiz (and the
    # weekly quiz on its day): the budget gates counted the check as free for it.
    checked = client.generate_json(
        LLMRequest(task="static_gk_check", system=GK_VERIFY_SYSTEM, prompt=gk_verify_prompt(questions),
                   payload={"questions": questions}, prefer_provider=prefer, keep_calls=1 + reserve)
    )
    out.checked_by = getattr(client, "last_provider", "")
    verified, reasons = verify_gk(checked, proposed)
    out.rejected.extend(reasons)
    if not verified:
        return
    # Unaudited sentences are dropped, never shown: the audit is what catches a
    # garbled or half-true sentence whose question the blind check got right.
    # The audit, then the MCQs and their check (and ``reserve`` more of each).
    if not calls_fit(client, own=1 + reserve, checks=2 + reserve, prefer=prefer):
        out.rejected.append(f"audit skipped (model budget low): {len(verified)} unaudited item(s) dropped")
        return
    try:
        audited = client.generate_json(_audit_request(shown, verified, prefer, keep_calls=1 + reserve))
        kept, reasons = audit_gk(audited, verified)
    except LLMError as exc:
        out.rejected.append(f"audit failed ({type(exc).__name__}): {len(verified)} unaudited item(s) dropped")
        return
    out.audited_by = getattr(client, "last_provider", "")
    out.rejected.extend(reasons)
    for item in kept:
        story = smap[item["story"]]
        out.items.setdefault(story["event_id"], []).append({k: item[k] for k in ("statement", "question", "answer", "answer_en", "kind")})


def enrich_static_gk(
    client: LLMClient,
    stories: list[dict],
    second_round: bool = True,
    today: date | None = None,
    recent: list[tuple[str, str]] | tuple = (),
    avoid: list[str] | tuple = (),
    prefer: str = "",
    reserve: int = 0,
) -> GkOutcome:
    """Propose, blind-check and audit related static GK for ``stories``.
    ``today`` drives the recent-year rule; ``recent`` (answer_en, question)
    and ``avoid`` (statements) are what went out in the last 30 days;
    ``prefer`` names the provider for the check calls; ``reserve`` main-model
    and check calls are left for later work (the weekly quiz). Stories left with
    nothing may get one narrower second round, checked the same way. Raises
    LLMError subclasses like any model call; callers treat the section as
    optional."""
    out = GkOutcome()
    if not stories:
        return out
    avoid = list(avoid)[:MAX_AVOID]
    _gk_round(client, stories, MAX_PER_STORY, False, out, today, recent, avoid, prefer, reserve)
    missing = [st for st in stories if st["event_id"] not in out.items]
    # The round's proposal, check and audit, then the MCQs and their check.
    if second_round and missing and calls_fit(client, own=2 + reserve, checks=3 + reserve, prefer=prefer):
        try:
            _gk_round(client, missing, 2, True, out, today, recent, avoid, prefer, reserve)
        except (InvalidResponseError, CallsKeptError) as exc:  # round 1's checked GK stays
            out.rejected.append(f"second round: {exc}")
    if out.rejected:
        kept = sum(len(v) for v in out.items.values())
        log.info("Static GK: kept %d of %d proposed; dropped: %s", kept, out.proposed, "; ".join(out.rejected[:8]))
    return out
