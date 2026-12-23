"""Weekly revision and monthly compilation.

Events and articles are pruned after ``state.retention_days``, so every
delivered edition also leaves a compact *digest*: per story its headline,
syllabus topic, must-remember facts and verified static GK. The weekly
revision (added to that weekday's edition) and the monthly PDF (on the 1st)
are built only from these digests, so they never depend on pruned records
and never contain anything that was not already checked and sent. What a
person has corrected since in the app feed's file of an edition goes out as
corrected (:func:`entries_between`). Stored static GK is checked again
whenever it goes out (:func:`checked_gk`), so a rule or retraction added
later also cleans what was sent before it.

The weekly revision shows one entry per *thread*, a storyline reported on
one or more days (:func:`weekly_threads`), picked with subject quotas
(:func:`top_entries`): the 2026-11-27 revision had 15 entries, five of them
on the ICJ's Rohingya ruling and none on science, environment or Bangladesh
affairs. Its facts are cleaned when read (:func:`weekly_facts`); stored
digests are never changed.
"""

from __future__ import annotations

import hashlib
import re
import unicodedata
from collections import Counter
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from datetime import date, timedelta

# _LATIN_WORD: a lowercase English word, as analysis.prelims_ok counts them.
from .analysis import _LATIN_WORD, standalone
from .config import SUBJECTS
from .deduplicator import UnionFind, title_signature
from .enrichment import MAX_PER_STORY, gk_problem
from .questions import explanation_with_source, quizzable
from .render import GK_NOTE, NAME, OPTION_LABELS, bn_date, bn_month, bn_num, esc, link
from .scoring import SAME_EVENT_SHARED, EventMatcher
from .util import dhaka_time, fold_number_words, group_figures, normalize_text, tokens

WEEKDAYS = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
FACTS_PER_STORY = 3
# Every GK item the edition showed: the 30-day repeat rule must see them all.
GK_PER_STORY = MAX_PER_STORY
# A digest keeps the screening exam hook (the weekly's same-event test reads
# it) up to this many characters.
HOOK_CHARS = 160
# Weekly revision (top_entries): at most PER_SUBJECT threads of one subject,
# and a slot for each RESERVED_SUBJECTS subject when the week has a thread on
# it scoring at least RESERVE_MIN_SCORE.
PER_SUBJECT = 2
RESERVED_SUBJECTS = ("science_technology", "environment_climate", "bangladesh_affairs")
RESERVE_MIN_SCORE = 70
# A thread scores its best story's score plus DAY_BONUS for each further day
# it was reported on, at most DAY_BONUS_MAX.
DAY_BONUS = 2
DAY_BONUS_MAX = 6
GK_PER_THREAD = 1
# A fact from an older digest with more than this share of Latin letters
# among its letters is an English leftover ("Tk 6,27,400 crore").
MAX_LATIN_SHARE = 0.3
# A fact is left out of the revision when at least this share of its words,
# and every number of it, are in one fact already shown (by this entry or a
# better one): the 11-27 revision said the ICJ ruled genocide in two entries.
SAME_FACT_SHARE = 0.75
# A figure links two stories on one topic only with at least FIGURE_DIGITS
# significant digits ("627404" does, "17,000" doesn't), a percentage written
# with decimals also with PERCENT_DIGITS ("7.3%"). Whole percentages are too
# common to tell stories apart: in the 11-28..12-03 digests four pairs of
# unrelated stories shared one (91%, 98%, 47%, 25%), "91%" a measles report
# and a whooping-cough outbreak on the same syllabus topic.
FIGURE_DIGITS = 3
PERCENT_DIGITS = 2

_BN = "ঀ-৿"


def _nfc_rx(pattern: str, flags: int = 0) -> re.Pattern:
    # Letters such as ড় and য় have two Unicode spellings: patterns and text in NFC.
    return re.compile(unicodedata.normalize("NFC", pattern), flags)


# Relative time as whole words (and আজকের, গতকালের ...): wrong a few days
# later (the 11-27 revision said the Security Council meets "আজ" two days
# after it met). standalone() catches other forms, but not all of these.
# "This month" too: a week's window often spans two months (a 11-29 fact
# said "এই মাসে" in the revision of 12-04); and "next week" (an 11-15 APEC
# preview in the revision of 11-20). Only the endings of সপ্তাহ/মাস, so
# "এই মাস্টারপ্ল্যান" stays.
# "This/next/last year" and "next <month>" too: wrong once the year or month
# turns (the December monthly goes out on 1 January; "আগামী জানুয়ারি" in a
# December story is then this month, or a year away).
_PERIOD = r"(?:সপ্তাহ|মাস|বছর)(?:ে|ের|েই|েরই|টি|টিতে|জুড়ে|ব্যাপী)?"
# A year stated right after the month keeps it true ("আগামী জানুয়ারি(,) ২০২৭
# থেকে"); a case-marked month or another figure does not ("আগামী মার্চে ১২০০
# মেগাওয়াট").
_NEXT_MONTH = (r"আগামী\s+(?:জানুয়ারি|ফেব্রুয়ারি|মার্চ|এপ্রিল|মে|জুন|জুলাই|আগস্ট|সেপ্টেম্বর|অক্টোবর|নভেম্বর|ডিসেম্বর)"
               r"(?:(?:ে|ের|র|েই|রই|তে|তেই|য়ে|য়ের|য়েই)(?![ঀ-৿])"
               r"|(?![ঀ-৿])(?!\s*,?\s*(?:১৯|২০|19|20)[০-৯0-9]{2}(?![০-৯0-9])))")
_RELATIVE_WORD = _nfc_rx(
    rf"(?<![{_BN}])(?:আজ(?:কের|কে)?|গতকাল(?:ের|কের|কে)?|আগামীকাল(?:ের|কের|কে)?|(?:এই|এ|চলতি|আগামী|গত)\s+{_PERIOD}"
    rf"|{_NEXT_MONTH})(?![{_BN}])"
    r"|\b(?:today|yesterday|tomorrow|tonight|(?:this|next|last)\s+(?:week|month|year))\b",
    re.I,
)
# Casualty counts: not exam facts, and outdated by the next report.
_CASUALTY = re.compile(rf"(?<![{_BN}])(?:নিহত|আহত)|\b(?:killed|injured|dead)\b", re.I)
# English number and currency words outside brackets: leftovers of older
# digests that the Latin share alone lets through ("৪১ million মানুষ ...",
# "... Tk 18,505,95 কোটি এবং খেলাপি ঋণ ছিল 32.78 percent").
_ENGLISH_UNIT = re.compile(r"(?<![A-Za-z])(?:Tk|crore|lakh|million|billion|trillion|percent|per\s?cent)(?![A-Za-z])", re.I)
# How a report says something is still to come ("রায় দিতে যাচ্ছে", "কার্যকর
# হবে", "বাড়তে পারে"): from an older story of a thread it is out of date
# once a newer one says what happened (the ICJ's ruling, the High Court's stay).
_PROSPECTIVE = _nfc_rx(rf"(?:[{_BN}]বেন?|যাচ্ছেন?|হচ্ছে|পারেন?)\s*[।.!]?\s*$")
_ASIDE = re.compile(r"\([^)]*\)|\[[^\]]*\]")
# A capitalised word (a name: 'Bank Resolution Act', 'Meta') and a quoted title
# ('‘The End of Everything’') are not English left in a Bengali fact.
_NAME_WORD = re.compile(r"(?<![A-Za-z])[A-Z][A-Za-z0-9&.'’-]*")
_QUOTED = re.compile(r"[‘“][^’”]*[’”]|'[^']*'|\"[^\"]*\"")
# A figure and the percent sign or word after it (in util.fold_number_words
# output, where Bengali digits are ASCII and place-value words are folded).
_FIGURE = re.compile(r"(\d+(?:[.,]\d+)*)(\s*(?:%|percent\b|per\s+cent\b|শতাংশ))?", re.I)
_ACRONYM = re.compile(r"(?<![A-Za-z0-9])[A-Z][A-Z0-9]{2,}(?![A-Za-z0-9])")


def _standalone(facts: object) -> list[str]:
    """Facts that still read correctly a week later ("আজ", "তিনি" don't).
    Applied when reading too, so digests saved before this check are cleaned.
    Anything but a list (a damaged digest) has none."""
    return [f for f in facts if isinstance(f, str) and standalone(f)] if isinstance(facts, list) else []


def _text(value: object) -> str:
    return value if isinstance(value, str) else ""


def _number(value: object) -> float:
    return float(value) if isinstance(value, (int, float)) and not isinstance(value, bool) else 0.0


def _parent_id(followup_of: object) -> str:
    """The event id a story follows up, from screening's followup_of record
    (a dict with event_id) or a bare id."""
    if isinstance(followup_of, dict):
        followup_of = followup_of.get("event_id")
    return _text(followup_of)


def _short(text: str, limit: int) -> str:
    """``text`` cut at a word boundary to at most ``limit`` characters."""
    text = " ".join(text.split())
    if len(text) <= limit:
        return text
    cut = text[:limit]
    return (cut.rsplit(" ", 1)[0] if " " in cut else cut).rstrip(" ,;:")


def _thread_keys(event_id: object, followup_of: object, priority: object, hook: object) -> dict:
    """What groups a story into a weekly thread: its event id ("eid"), the
    event screening found it follows up ("fu"), its screening priority ("pr")
    and exam hook ("hook"). Keys without a value are left out."""
    out: dict = {}
    if _text(event_id):
        out["eid"] = event_id
    if _parent_id(followup_of):
        out["fu"] = _parent_id(followup_of)
    if isinstance(priority, (int, float)) and not isinstance(priority, bool):
        out["pr"] = priority
    if _text(hook).strip():
        out["hook"] = _short(hook, HOOK_CHARS)
    return out


def _bd_date(published_at: object) -> str:
    local = dhaka_time(published_at) if isinstance(published_at, str) else None
    return local.date().isoformat() if local else ""


def _published_day(s: dict, day: str) -> str:
    """A digest's story date (Bangladesh time), else its edition date."""
    p = s.get("p")
    return p if isinstance(p, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", p) else day


def _to_remember(facts: Iterable[tuple[str, object]]) -> list[str]:
    """What a digest keeps of a story's (fact, asked in the prelims) pairs."""
    alone = [(fact, prelims) for fact, prelims in facts if standalone(fact)]
    return ([fact for fact, prelims in alone if prelims] or [fact for fact, _ in alone][:2])[:FACTS_PER_STORY]


def digest_story(story: dict) -> dict:
    note = story["analysis"]
    gk = (note.get("static_gk") or [])[:GK_PER_STORY]
    return {
        "h": note["headline_bn"],
        "topic": note.get("syllabus_label") or note.get("syllabus_topic") or "",
        "subject": (note.get("categories") or [""])[0],
        "score": note.get("score", 0),
        "f": _to_remember((f["fact"], f.get("prelims")) for f in note.get("key_facts", [])),
        "g": [g["statement"] for g in gk],
        # The verified question and answers, parallel to "g": the weekly quiz
        # asks exactly what was checked, and the repeat rule can see them.
        "gq": [[g.get("question", ""), g.get("answer", ""), g.get("answer_en", "")] for g in gk],
        "q": note.get("likely_question", ""),
        "u": story.get("primary_url", ""),
        "src": story.get("primary_source", ""),
        # The story's Bangladesh date: the weekly quiz counts months and years
        # from it (an edition on 1 January carries stories of 31 December).
        **({"p": _bd_date(story.get("published_at"))} if _bd_date(story.get("published_at")) else {}),
        # The weekly revision's thread keys; digests saved before them have
        # none (see digest_links).
        **_thread_keys(
            story.get("event_id"), story.get("followup_of") or note.get("followup_of"), story.get("priority"), story.get("hook")
        ),
    }


def digest_links(state: dict) -> dict:
    """Thread keys for digests saved before they kept them, from the
    delivered editions whose events are still in state (state.retention_days,
    longer than the weekly window): "stories" maps (edition date, normalised
    headline) to the keys digest_story stores now, and "parents" maps each
    kept event to the event it follows up, so that a follow-up chain is also
    followed through stories outside the window."""
    events = state.get("events") or {}
    stories: dict[tuple[str, str], dict] = {}
    for key, ed in (state.get("editions") or {}).items():
        if not isinstance(ed, dict) or ed.get("status") != "delivered":
            continue
        day = str(ed.get("edition_date") or key)[:10]
        for eid in ed.get("story_event_ids") or []:
            ev = events.get(eid) if isinstance(eid, str) else None
            headline = (ev.get("analysis") or {}).get("headline_bn") if isinstance(ev, dict) else None
            if isinstance(headline, str) and headline:
                screening = ev.get("screening") or {}
                stories[(day, normalize_text(headline))] = _thread_keys(
                    eid, screening.get("followup_of"), screening.get("priority"), screening.get("exam_hook")
                )
    parents = {}
    for eid, ev in events.items():
        parent = _parent_id((ev.get("screening") or {}).get("followup_of")) if isinstance(ev, dict) else ""
        if parent and parent != eid:
            parents[eid] = parent
    return {"stories": stories, "parents": parents}


def gk_lookup(state: dict) -> dict[str, tuple[str, str, str]]:
    """Statement -> (question, answer, answer_en) from the events still in
    state, for digests saved before they kept the question."""
    out: dict[str, tuple[str, str, str]] = {}
    for ev in (state.get("events") or {}).values():
        for g in (ev.get("analysis") or {}).get("static_gk") or []:
            if isinstance(g, dict) and isinstance(g.get("statement"), str):
                out[normalize_text(g["statement"])] = (g.get("question") or "", g.get("answer") or "", g.get("answer_en") or "")
    return out


def gk_items(s: dict, lookup: dict | None = None) -> list[tuple[str, str, str, str]]:
    """A digest story's GK as (statement, question, answer, answer_en); the
    question is empty when neither the digest nor an event still has it."""
    gq = s.get("gq") if isinstance(s.get("gq"), list) else []
    out = []
    for i, statement in enumerate(s.get("g") if isinstance(s.get("g"), list) else []):
        if not isinstance(statement, str):
            continue
        qa = gq[i] if i < len(gq) and isinstance(gq[i], list) and len(gq[i]) == 3 else (lookup or {}).get(normalize_text(statement), ("", "", ""))
        out.append((statement, *(x if isinstance(x, str) else "" for x in qa)))
    return out


def checked_gk(s: dict, today: date, lookup: dict | None = None) -> list[tuple[str, str, str, str]]:
    """The story's stored GK that still passes today's rules and is not
    retracted (enrichment.gk_problem): what may go out again."""
    return [g for g in gk_items(s, lookup) if not gk_problem(g[0], today, g[1], g[3])]


def sent_gk(state: dict, first: date, last: date) -> list[tuple[str, str, str, str]]:
    """GK items sent in editions dated first..last, newest first: the repeat
    rule's memory and the "already sent" list in the GK prompt. Digests saved
    before they kept every item hold two per story; the events still in state
    supply the rest."""
    lookup = gk_lookup(state)
    out = [g for _day, s in reversed(entries_between(state, first, last)) for g in gk_items(s, lookup)]
    seen = {normalize_text(g[0]) for g in out}
    for ev in (state.get("events") or {}).values():
        if not first.isoformat() <= str(ev.get("included_in") or "")[:10] <= last.isoformat():
            continue
        for g in (ev.get("analysis") or {}).get("static_gk") or []:
            if isinstance(g, dict) and isinstance(g.get("statement"), str) and normalize_text(g["statement"]) not in seen:
                seen.add(normalize_text(g["statement"]))
                out.append((g["statement"], g.get("question") or "", g.get("answer") or "", g.get("answer_en") or ""))
    return out


def record_digest(state: dict, edition: dict, stories: list[dict], keep_days: int) -> None:
    """Store the compact record of a delivered edition and drop old ones."""
    if not stories:
        return
    day = edition.get("edition_date") or edition["date"][:10]
    if not isinstance(state.get("digest"), dict):
        state["digest"] = {}
    digests = state["digest"]
    digests[edition["date"]] = {"date": day, "stories": [digest_story(s) for s in stories]}
    cutoff = (date.fromisoformat(day) - timedelta(days=keep_days)).isoformat()
    # A damaged record (no date, not a record) goes too: nothing can read it.
    for key in [k for k, v in digests.items() if not (isinstance(v, dict) and _iso_day(v.get("date"))) or v["date"] < cutoff]:
        del digests[key]


def _iso_day(value: object) -> bool:
    """A YYYY-MM-DD date, as every digest record stores it."""
    if not (isinstance(value, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", value)):
        return False
    try:
        date.fromisoformat(value)
    except ValueError:
        return False
    return True


def entries_between(
    state: dict, first: date, last: date, corrected: Callable[[str], dict | None] = lambda key: None
) -> list[tuple[str, dict]]:
    """(date, story digest) for editions dated first..last, oldest first. A
    damaged record is skipped: it is read before the guarded weekly code (GK
    memory, the monthly PDF), so it would otherwise stop every edition.
    ``corrected`` gives an edition's file if a person has corrected it
    (feed.corrected_file): what was wrong in it must not go out again."""
    digests = state.get("digest") if isinstance(state.get("digest"), dict) else {}
    records = [(key, d) for key, d in digests.items() if isinstance(d, dict) and _iso_day(d.get("date"))]
    out = []
    for key, d in sorted(records, key=lambda kv: (kv[1]["date"], str(kv[0]))):
        day = d["date"]
        if first.isoformat() <= day <= last.isoformat():
            stories = [s for s in d["stories"] if isinstance(s, dict)] if isinstance(d.get("stories"), list) else []
            edition = corrected(str(key))
            out.extend((day, s) for s in (_as_corrected(stories, edition) if edition else stories))
    return out


def _as_corrected(stories: list[dict], edition: dict) -> list[dict]:
    """The digests with the texts of the edition's corrected file. A story
    taken out there is out here too, and so is the question on a GK line that
    now reads differently. As sent, if the file isn't made as it should be."""
    out = []
    try:
        for s in stories:
            for now in edition["stories"]:
                # Digests saved before they kept the event's id have the primary report's link.
                same = now["id"] == s["eid"] if s.get("eid") else s.get("u") in [link["url"] for link in now["sources"]]
                if same:
                    asked = {normalize_text(group_figures(g)): qa for g, *qa in gk_items(s)}
                    out.append({
                        **s,
                        "h": now["headline"],
                        "f": _to_remember((f["text"], f["prelims"]) for f in now["facts"]),
                        "g": list(now["gk"]),
                        "gq": [asked.get(normalize_text(g), ["", "", ""]) for g in now["gk"]],
                    })
                    break
    except (KeyError, TypeError, ValueError, AttributeError):
        return stories
    return out


def is_weekly_day(day: date, weekday: str) -> bool:
    return bool(weekday) and WEEKDAYS[day.weekday()] == weekday


# ------------------------------------------------------------------ weekly: facts


def _latin_share(text: str) -> float:
    letters = [c for c in text if c.isalpha()]
    return sum(c.isascii() for c in letters) / len(letters) if letters else 0.0


def _english_leftover(text: str) -> bool:
    """An older digest's fact left (partly) in English: more than
    MAX_LATIN_SHARE of its letters Latin, or, outside brackets, an English
    number or currency word (Tk, crore, million, percent ...) or two
    lowercase English words (the rule analysis.prelims_ok applies to new
    facts). Acronyms and names (ICJ, COP31, Meta, Bank Resolution Act), a
    quoted title and a bracketed English aside are fine: the share is
    measured without them (the Booker winner's novel was dropped)."""
    bare = _ASIDE.sub(" ", text)
    plain = _NAME_WORD.sub(" ", _QUOTED.sub(" ", bare))
    return _latin_share(plain) > MAX_LATIN_SHARE or bool(_ENGLISH_UNIT.search(bare)) or len(_LATIN_WORD.findall(bare)) >= 2


def weekly_facts(facts: object) -> list[str]:
    """A digest's facts as the weekly revision may show them, checked when
    read (stored digests are not changed): standalone (analysis.standalone),
    no relative time (আজ, গতকাল, আগামীকাল, এই/চলতি/আগামী/গত সপ্তাহ/মাস/বছর,
    আগামী জানুয়ারি ..., today, yesterday, tomorrow, tonight, this/next/last
    week/month/year), no casualty
    count (নিহত, আহত, killed, injured, dead) and not an English leftover of
    an older digest (:func:`_english_leftover`)."""
    out = []
    for fact in _standalone(facts):
        text = unicodedata.normalize("NFC", fact)
        if _RELATIVE_WORD.search(text) or _CASUALTY.search(text) or _english_leftover(text):
            continue
        out.append(fact)
    return out


# A separator inside a figure: "২৩০,০০০" (stored before 12-04) and "২,৩০,০০০"
# (util.bengalify since) are one word.
_DIGIT_GROUP = re.compile(r"(?<=[0-9০-৯]),(?=[0-9০-৯])")


def _fact_words(text: str) -> set[str]:
    """A fact's words, a bracketed aside included ("আদালত (ICJ)"), a figure
    as one word whatever its grouping."""
    return set(tokens(_DIGIT_GROUP.sub("", text)))


def _repeats(words: set[str], shown: list[set[str]]) -> bool:
    """A fact (its words) says what one already shown says: at least
    SAME_FACT_SHARE of its words, and every number of it, are in that fact
    (one wording serves many facts: "২০২৫-২৬ অর্থবছরে এলএনজি খাতে সরকার ১৪
    হাজার ৬০০ কোটি টাকা ভর্তুকি দিয়েছে" and the same of the power sector)."""
    numbers = {w for w in words if any(c.isdigit() for c in w)}
    return any(numbers <= other and len(words & other) >= SAME_FACT_SHARE * len(words) for other in shown)


def _line_key(text: str) -> str:
    """Normalised wording for spotting a repeated line: asides in brackets,
    punctuation, digit forms and grouping ignored ("আদালত (ICJ) জাতিসংঘের ..."
    and "আদালত জাতিসংঘের ..." are one line)."""
    return " ".join(tokens(_ASIDE.sub(" ", _DIGIT_GROUP.sub("", text or ""))))


def _same_gk(a: tuple, b: tuple) -> bool:
    """Two GK items (statement, question, answer, answer_en) say the same:
    the same normalised statement, every word of one statement in the other
    ("বাংলাদেশ ব্যাংক ১৯৭২ সালে প্রতিষ্ঠিত হয়" and "বাংলাদেশ ব্যাংক দেশের
    কেন্দ্রীয় ব্যাংক হিসেবে ১৯৭২ সালে প্রতিষ্ঠিত হয়"), or the same verified
    question with the same answer."""
    ka, kb = _line_key(a[0]), _line_key(b[0])
    if ka == kb:
        return True
    wa, wb = set(ka.split()), set(kb.split())
    if min(len(wa), len(wb)) >= 4 and (wa <= wb or wb <= wa):
        return True
    qa = _line_key(a[1])
    return bool(qa) and qa == _line_key(b[1]) and normalize_text(a[2]) == normalize_text(b[2])


# ------------------------------------------------------------------ weekly: threads


def _figures(text: str) -> set[str]:
    """Figures that identify a story, normalised to compare across wordings:
    Bengali digits and place-value words folded (util.fold_number_words),
    thousands separators and trailing decimal zeros dropped, rounded to 3
    significant figures ("৬ লাখ ২৭ হাজার ৪০৪" matches "6,27,400", "৩৩
    দশমিক ৮০" matches "33.8"). Years (1900-2100 without a separator) and
    figures with fewer than FIGURE_DIGITS significant digits are left out,
    except percentages with decimals from PERCENT_DIGITS on ("7.3%", not
    "91%"); a percentage only matches a percentage. Digits with two or more
    dots are a date, clause or version ("৩০.১১.২০২৬", "clause 7.2.10"), not
    a figure."""
    out = set()
    for m in _FIGURE.finditer(fold_number_words(text or "")):
        raw = m.group(1).replace(",", "")
        if raw.count(".") > 1:
            continue
        if "." in raw:
            raw = raw.rstrip("0").rstrip(".")
        digits = raw.replace(".", "").lstrip("0")
        if "." not in raw:
            if "," not in m.group(1) and len(raw) == 4 and 1900 <= int(raw) <= 2100:
                continue
            digits = digits.rstrip("0")
        percent = bool(m.group(2))
        if len(digits) >= FIGURE_DIGITS or (percent and "." in raw and len(digits) >= PERCENT_DIGITS):
            out.add(f"{float(raw):.3g}" + ("%" if percent else ""))
    return out


def _marks(s: dict) -> tuple[set[str], set[str], set[str]]:
    """A digest's distinctive figures and acronyms (3+ capitals or digits:
    COP31, ICJ, UNSC, NPL), both from its headline and facts, and the
    acronyms in its headline."""
    figures: set[str] = set()
    acronyms: set[str] = set()
    facts = s.get("f") if isinstance(s.get("f"), list) else []
    for text in [_text(s.get("h"))] + [f for f in facts if isinstance(f, str)]:
        figures |= _figures(text)
        acronyms |= set(_ACRONYM.findall(text))
    return figures, acronyms, set(_ACRONYM.findall(_text(s.get("h"))))


def _shared_marks(a: tuple[set[str], set[str], set[str]], b: tuple[set[str], set[str], set[str]]) -> set[str]:
    """What two digests' marks (:func:`_marks`) have in common: figures, and
    acronyms that one of the headlines names. An acronym only in both
    stories' facts is background: "WFP" joined a report on 16 hunger
    hotspots with Afghanistan's aid cuts in the 11-28..12-03 digests."""
    return (a[0] & b[0]) | (a[1] & b[1] & (a[2] | b[2]))


def _subject(s: dict) -> str:
    """A digest's subject; unknown subjects share one bucket ("")."""
    subject = s.get("subject")
    return subject if isinstance(subject, str) and subject in SUBJECTS else ""


def _entry_id(day: str, s: dict) -> str:
    return _text(s.get("eid")) or "w" + hashlib.sha256((day + _text(s.get("h"))).encode("utf-8")).hexdigest()[:10]


def _with_links(day: str, s: dict, links: dict | None) -> dict:
    """The digest with the thread keys it lacks taken from ``links`` (see
    digest_links); a copy, the stored digest is not changed."""
    found = ((links or {}).get("stories") or {}).get((day, normalize_text(_text(s.get("h")))))
    return {**found, **s} if found else s


@dataclass
class Thread:
    """One storyline of the weekly window: its digests as (date, digest,
    position in the window), oldest first. Its score is the best story's
    plus DAY_BONUS per further day reported (at most DAY_BONUS_MAX); its
    subject is the best story's; ``subjects`` are all its stories' subjects
    (any of them fills a reserved subject's slot)."""

    id: str
    members: list[tuple[str, dict, int]]
    days: list[str] = field(init=False)
    score: float = field(init=False)
    subject: str = field(init=False)
    subjects: set[str] = field(init=False)
    priority: float = field(init=False)

    def __post_init__(self) -> None:
        self.days = sorted({day for day, _s, _p in self.members})
        best = max(self.members, key=lambda m: (_number(m[1].get("score")), m[0], -m[2]))
        bonus = min(DAY_BONUS_MAX, DAY_BONUS * (len(self.days) - 1))
        self.score = round(_number(best[1].get("score")) + bonus, 1)
        self.subject = _subject(best[1])
        self.subjects = {_subject(s) for _d, s, _p in self.members}
        self.priority = max(_number(s.get("pr")) for _d, s, _p in self.members)

    def newest_first(self) -> list[tuple[str, dict, int]]:
        """Members by date, newest first; on one day the best-scored first."""
        return sorted(self.members, key=lambda m: (m[0], _number(m[1].get("score")), -m[2]), reverse=True)


def _same_event_test(stories: list[dict]):
    """The selection's same-event test (scoring.EventMatcher, word rarity
    measured over these digests) as ``test(a, b)`` on positions in
    ``stories``. A digest pairs a Bengali headline with an English exam hook;
    in one signature a word of both (ছয়/six, নভেম্বরে/November, টাকা/Tk)
    counts twice, and in a replay of the 11-28..12-03 digests that joined
    remittances with exports, a metro line with an airport fee and US tariffs
    with measles. So headlines and hooks are matched apart: one event when
    either shares SAME_EVENT_SHARED rare words, or each shares one fewer.
    Stories on different syllabus topics also need a rare headline word in
    common: over one week's digests, generic hook words count as rare, and
    hooks alone joined a PM's order on project costs with New Zealand's
    election (prime, minister, party), Gaza's lost development with AIDS
    funding (that, warned, decades) and US tariffs with the garment wage
    (garment, sector, wage)."""
    heads = [title_signature(_text(s.get("h"))) for s in stories]
    hooks = [title_signature(_text(s.get("hook"))) for s in stories]
    by_head, by_hook = EventMatcher(heads), EventMatcher(h for h in hooks if h)

    def test(a: int, b: int) -> bool:
        head = len(by_head.rare_shared(heads[a], heads[b]))
        topic = stories[a].get("topic")
        if not head and not (topic and topic == stories[b].get("topic")):
            return False
        shared = sorted((head, len(by_hook.rare_shared(hooks[a], hooks[b]))))
        return shared[1] >= SAME_EVENT_SHARED or shared[0] >= SAME_EVENT_SHARED - 1

    return test


def weekly_threads(entries: list[tuple[str, dict]], links: dict | None = None) -> list[Thread]:
    """Group the window's digests into threads. Two stories are one thread
    when they are one event (eid); when one follows the other up (fu, along
    the chain, also through stories outside the window that
    ``links["parents"]`` knows); when they have the same syllabus topic and
    share a distinctive figure or acronym (:func:`_shared_marks`); or when the
    selection's same-event test says so (:func:`_same_event_test`, over the
    window's headlines and exam hooks). Union-find makes threads transitive.
    Digests without thread keys get them from ``links`` (digest_links) while
    their events are kept; without either they group by the last two rules."""
    # A damaged digest without a headline can't be shown: left out.
    items = [(day, _with_links(day, s, links), i) for i, (day, s) in enumerate(entries) if isinstance(s, dict) and _text(s.get("h")).strip()]
    nodes = [f"s{i:05d}" for i in range(len(items))]
    uf = UnionFind()
    parents = (links or {}).get("parents") or {}
    for node, (_day, s, _i) in zip(nodes, items):
        uf.add(node)
        if _text(s.get("eid")):
            uf.union(node, "e:" + s["eid"])
        child, parent, seen = node, _text(s.get("fu")), set()
        while parent and parent not in seen:
            seen.add(parent)
            uf.union(child, "e:" + parent)
            child, parent = "e:" + parent, _text(parents.get(parent))
    marks = [_marks(s) for _d, s, _i in items]
    same_event = _same_event_test([s for _d, s, _i in items])
    for a in range(len(items)):
        topic = items[a][1].get("topic")
        for b in range(a + 1, len(items)):
            same_topic = bool(topic) and topic == items[b][1].get("topic")
            if (same_topic and _shared_marks(marks[a], marks[b])) or same_event(a, b):
                uf.union(nodes[a], nodes[b])
    groups: dict[str, list[tuple[str, dict, int]]] = {}
    for node, item in zip(nodes, items):
        groups.setdefault(uf.find(node), []).append(item)
    threads = []
    for members in groups.values():
        members.sort(key=lambda m: (m[0], m[2]))
        threads.append(Thread(_entry_id(members[0][0], members[0][1]), members))
    return threads


def _rank(t: Thread) -> tuple:
    # Ties go to the higher screening priority, then to the newer storyline.
    return (-t.score, -t.priority, -date.fromisoformat(t.days[-1]).toordinal(), t.id)


def _pick_threads(threads: list[Thread], n: int, first: set[str] | frozenset = frozenset()) -> list[tuple[Thread, str]]:
    """Up to ``n`` threads, best first, each with the subject it counts as:
    first a slot for each RESERVED_SUBJECTS subject the picks don't cover yet,
    taken by the best thread with a story on it when that thread scores at
    least RESERVE_MIN_SCORE (it then counts as that subject), then the rest
    by score as their own subject; at most PER_SUBJECT per subject. Threads
    whose id is in ``first`` come before all others throughout ("best")."""
    ranked = sorted(threads, key=lambda t: (bool(first) and t.id not in first, _rank(t)))
    picked: dict[str, tuple[Thread, str]] = {}
    per_subject: Counter = Counter()

    def take(t: Thread, subject: str) -> None:
        picked[t.id] = (t, subject)
        per_subject[subject] += 1

    for subject in RESERVED_SUBJECTS:
        if len(picked) >= n or any(subject in t.subjects for t, _s in picked.values()):
            continue
        best = next((t for t in ranked if t.id not in picked and subject in t.subjects and t.score >= RESERVE_MIN_SCORE), None)
        if best is not None:
            take(best, subject)
    for t in ranked:
        if len(picked) >= n:
            break
        if t.id not in picked and per_subject[t.subject] < PER_SUBJECT:
            take(t, t.subject)
    return sorted(picked.values(), key=lambda pick: _rank(pick[0]))


def _merge_thread(
    t: Thread, subject: str, today: date, lookup: dict | None, used_gk: list[tuple], shown: list[set[str]] | None = None
) -> tuple[str, dict, int]:
    """A thread as one weekly entry of ``subject``, dated its newest day.

    Facts are cleaned (weekly_facts); an older story's facts that something
    is still to come (_PROSPECTIVE) are left out, and so is a fact that
    repeats one already shown (_repeats; ``shown`` holds the words of the
    facts better threads show). The headline, link and first facts are the
    newest story's that still has a fact to show (the newest story's if none
    has: the 11-27 revision's top storyline was headed by a story whose
    facts were all English leftovers); then come the other stories' facts,
    newest first, at most FACTS_PER_STORY in all. GK: GK_PER_THREAD checked item
    not already in ``used_gk`` (the GK shown by better threads)."""
    shown = [] if shown is None else shown
    members = t.newest_first()
    day, _newest, position = members[0]

    def offered(member: tuple[str, dict, int]) -> list[tuple[str, set[str]]]:
        out = []
        for fact in weekly_facts(member[1].get("f")):
            if member[0] < day and _PROSPECTIVE.search(unicodedata.normalize("NFC", fact)):
                continue
            words = _fact_words(fact)
            if words and not _repeats(words, shown):
                out.append((fact, words))
        return out

    offers = [(m, offered(m)) for m in members]
    lead = next((m for m, facts in offers if facts), members[0])
    offers.sort(key=lambda o: o[0] is not lead)  # stable: the rest stay newest first
    facts: list[str] = []
    # Each fact's own story: a weekly fact is dated by it, and a question on the fact names it.
    fact_days: list[str] = []
    fact_from: list[list[str]] = []
    picked: list[set[str]] = []
    for m, candidates in offers:
        for fact, words in candidates:
            if len(facts) < FACTS_PER_STORY and not _repeats(words, picked):
                facts.append(fact)
                fact_days.append(_published_day(m[1], m[0]))
                fact_from.append([_text(m[1].get(k)) for k in ("eid", "u", "src")])
                picked.append(words)
    shown.extend(picked)
    gk: list[tuple] = []
    for m, _candidates in offers:
        for item in checked_gk(m[1], today, lookup):
            if len(gk) < GK_PER_THREAD and not any(_same_gk(item, u) for u in used_gk + gk):
                gk.append(item)
    used_gk.extend(gk)
    head = lead[1]
    entry = {
        "h": head["h"],
        "topic": head.get("topic", ""),
        "subject": subject,
        "score": t.score,
        "f": facts,
        "g": [g[0] for g in gk],
        "gq": [list(g[1:]) for g in gk],
        "q": head.get("q", ""),
        "u": head.get("u", ""),
        "src": head.get("src", ""),
        "thread": t.id,
        # The headline's own story: the thread's id is its oldest one's.
        "eid": _text(head.get("eid")),
        "days": len(t.days),
        "since": t.days[0],
        # Story dates (a 31 December story in the 1 January edition is not a
        # 2027 story): the lead's, and each fact's, in the order of "f".
        "p": _published_day(head, lead[0]),
        "fd": fact_days,
        "fs": fact_from,
    }
    return day, entry, position


def top_entries(
    entries: list[tuple[str, dict]], n: int, today: date | None = None, lookup: dict | None = None, links: dict | None = None
) -> list[tuple[str, dict]]:
    """The week's most important storylines, one entry per thread
    (:func:`weekly_threads`, :func:`_merge_thread`), picked with subject
    quotas (:func:`_pick_threads`) and shown in date order. Stored GK is
    re-checked as of ``today`` (default: the newest entry's date); a GK line,
    and a fact, goes out once in the whole revision (better threads first)."""
    if today is None:
        today = max((date.fromisoformat(day) for day, _s in entries), default=date.today())
    used_gk: list[tuple] = []
    shown: list[set[str]] = []
    threads = weekly_threads(entries, links)
    # A storyline none of whose stories has a fact to show is a bare headline
    # with at most one GK line (three of the four November-December revisions
    # had one, picked over 27-45 storylines with facts): it comes after every
    # storyline with facts, for a reserved subject's slot too, and fills only
    # the slots they leave.
    with_facts = {t.id for t in threads if any(weekly_facts(s.get("f")) for _d, s, _p in t.members)}
    picks = _pick_threads(threads, n, with_facts)
    merged = [_merge_thread(t, subject, today, lookup, used_gk, shown) for t, subject in picks]
    return [(day, entry) for day, entry, _p in sorted(merged, key=lambda m: (m[0], m[2]))]


# ------------------------------------------------------------------ weekly: output


def weekly_when(day: str, s: dict) -> str:
    """An entry's date as shown; a thread reported on several days says so."""
    days = s.get("days")
    when = bn_date(date.fromisoformat(day))
    return f"{when} · {bn_num(days)} দিনের খবর" if isinstance(days, int) and days > 1 else when


def weekly_items(entries: list[tuple[str, dict]], last: date, lookup: dict | None = None) -> list[tuple[str, dict, list[str], list[str]]]:
    """(date, entry, facts, GK statements) for each weekly entry as shown:
    facts checked when read (weekly_facts), stored GK re-checked as of
    ``last`` and each GK line shown once in the whole revision."""
    shown: list[tuple] = []
    out = []
    for day, s in entries:
        gk = []
        for item in checked_gk(s, last, lookup):
            if not any(_same_gk(item, u) for u in shown):
                shown.append(item)
                gk.append(group_figures(item[0]))
        out.append((day, s, [group_figures(f) for f in weekly_facts(s.get("f"))], gk))
    return out


def weekly_fact_pool(
    entries: list[tuple[str, dict]], limit: int = 40, today: date | None = None, lookup: dict | None = None
) -> list[dict]:
    """MCQ facts from the weekly revision's entries (verified when first
    sent): the settled article facts it shows (weekly_facts) and GK items that
    still pass today's rules (``today``, default the newest entry's date) with
    the question their check verified. A thread's facts share its id as
    event_id, so the story cap limits each storyline (one week's quiz once had
    four ICJ/UN questions); an entry not built by top_entries is a thread of
    its own."""
    if today is None:
        today = max((date.fromisoformat(day) for day, _s in entries), default=date.today())
    pool: list[dict] = []
    for depth in range(max(FACTS_PER_STORY, GK_PER_STORY)):
        for day, s in entries:
            published = _published_day(s, day)
            # A thread's facts come from several stories: each has its own one's date, id
            # and source ("fd" and "fs", in the order of "f").
            facts, dates, origins = (s.get(k) if isinstance(s.get(k), list) else [] for k in ("f", "fd", "fs"))
            fact_day = {f: _published_day({"p": d}, published) for f, d in zip(facts, dates) if isinstance(f, str)}
            fact_from = {f: dict(zip(("story_id", "url", "source_name"), o)) for f, o in zip(facts, origins)
                         if isinstance(f, str) and isinstance(o, list) and len(o) == 3 and all(_text(x) for x in o)}
            base = {
                "story": s["h"],
                "subject": _subject(s) or "bangladesh_affairs",
                "event_id": _text(s.get("thread")) or _entry_id(day, s),
                "story_id": _text(s.get("eid")),
                "url": s.get("u", ""),
                "source_name": s.get("src", ""),
                "year": published[:4],
                "published": published,
            }
            article = [
                {"fact": f, "evidence": f, "basis": "article", "published": on, "year": on[:4], **fact_from.get(f, {})}
                for f in weekly_facts(s.get("f")) if quizzable(f, on := fact_day.get(f, published))
            ]
            gk = [
                {"fact": g, "evidence": g, "basis": "gk", "gk_question": q, "gk_answers": [a, a_en]}
                for g, q, a, a_en in checked_gk(s, today, lookup) if q and a
            ]
            for items in (article, gk):
                if depth < len(items) and len(pool) < limit:
                    pool.append({"fact_id": f"f{len(pool) + 1}", **base, **items[depth]})
    return pool


def render_weekly(
    entries: list[tuple[str, dict]], first: date, last: date, mcqs: list[dict], lookup: dict | None = None
) -> list[str]:
    """Telegram sections: the week's must-remember facts, then MCQs with
    hidden answers and explanations. Stored GK is re-checked as of ``last``."""
    if not entries:
        return []
    lines = [
        f"📅 <b>সাপ্তাহিক রিভিশন</b> — {bn_date(first)} থেকে {bn_date(last)}",
        f"<i>এই সপ্তাহে পাঠানো সবচেয়ে গুরুত্বপূর্ণ খবরের মনে রাখার তথ্য (প্রতিবেদন থেকে) ও 📚 প্রাসঙ্গিক সাধারণ জ্ঞান ({esc(GK_NOTE)})।</i>",
    ]
    sections = ["\n".join(lines)]
    for i, (day, s, facts, gk) in enumerate(weekly_items(entries, last, lookup), start=1):
        block = [f"<b>{bn_num(i)}. {esc(s['h'])}</b> <i>({weekly_when(day, s)})</i>"]
        block.extend(f"• {esc(f)}" for f in facts)
        block.extend(f"• 📚 {esc(g)}" for g in gk)
        sections.append("\n".join(block))
    if mcqs:
        q_lines = [f"<b>🧠 সাপ্তাহিক অনুশীলনী ({bn_num(len(mcqs))}টি MCQ)</b>", ""]
        for i, q in enumerate(mcqs, start=1):
            q_lines.append(f"<b>প্রশ্ন {bn_num(i)}.</b> {esc(q['question'])}")
            q_lines.extend(f"   ({OPTION_LABELS[j]}) {esc(opt)}" for j, opt in enumerate(q["options"]))
            ans = f"({OPTION_LABELS[q['answer_index']]}) {q['options'][q['answer_index']]}"
            q_lines.append(f"   ✅ <tg-spoiler>{esc(ans)}</tg-spoiler>")
            q_lines.append(f"   💡 <tg-spoiler>{esc(explanation_with_source(q))}</tg-spoiler>")
            q_lines.append("")
        sections.append("\n".join(q_lines).rstrip())
    return sections


def previous_month(day: date) -> tuple[str, date, date]:
    """("YYYY-MM", first day, last day) of the month before ``day``."""
    last = day.replace(day=1) - timedelta(days=1)
    return last.strftime("%Y-%m"), last.replace(day=1), last


def render_monthly_pdf_html(
    month: str, entries: list[tuple[str, dict]], css: str, today: date | None = None, lookup: dict | None = None
) -> str:
    """A printable month of current affairs, grouped by subject. Stored GK is
    re-checked as of ``today`` (default: the newest entry's date)."""
    if today is None:
        today = max((date.fromisoformat(day) for day, _s in entries), default=date.today())
    shown = [(day, s) for day, s in entries if _text(s.get("h"))]  # a damaged story has no headline
    by_subject: dict[str, list[tuple[str, dict]]] = {}
    for day, s in shown:
        by_subject.setdefault(_subject(s), []).append((day, s))
    body = [
        '<header class="masthead"><div><h1>মাসিক কারেন্ট অ্যাফেয়ার্স সংকলন</h1>'
        f'<div class="meta">{NAME} · {bn_month(month)} · {bn_num(len(shown))}টি খবর</div></div></header>',
        '<div class="notice info">প্রতিদিনের ব্রিফিংয়ে পাঠানো খবরের মনে রাখার তথ্য (প্রতিবেদন থেকে) ও 📚 প্রাসঙ্গিক সাধারণ জ্ঞান '
        f"({esc(GK_NOTE)})। গুরুত্বপূর্ণ তথ্য মূল সূত্রে মিলিয়ে নিন।</div>",
    ]
    order = [k for k in SUBJECTS if k in by_subject] + [k for k in by_subject if k not in SUBJECTS]
    for subject in order:
        body.append(f'<h2 class="section-title">{esc(SUBJECTS.get(subject, "অন্যান্য"))}</h2>')
        for day, s in by_subject[subject]:
            gk = "".join(f"<li>📚 {esc(group_figures(g[0]))}</li>" for g in checked_gk(s, today, lookup))
            items = "".join(f"<li>{esc(group_figures(f))}</li>" for f in weekly_facts(s.get("f", []))) + gk
            source = f' · {link(_text(s.get("u")), _text(s.get("src")) or "সূত্র")}' if _text(s.get("u")) else ""
            body.append(
                f'<section class="story"><h3>{esc(_text(s.get("h")))}</h3>'
                f'<div class="tags">{bn_date(date.fromisoformat(day))} · {esc(_text(s.get("topic")))}{source}</div>'
                + (f"<ul>{items}</ul>" if items else "")  # the headline alone still tells the story
                + "</section>"
            )
    csp = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:"
    return (
        '<!doctype html><html lang="bn"><head><meta charset="utf-8">'
        f'<meta http-equiv="Content-Security-Policy" content="{csp}">'
        f"<title>{NAME}: মাসিক সংকলন — {bn_month(month)}</title><style>{css}</style></head><body>"
        + "\n".join(body) + "</body></html>"
    )
