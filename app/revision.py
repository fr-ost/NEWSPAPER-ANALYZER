"""Weekly revision and monthly compilation.

Events and articles are pruned after ``state.retention_days``, so every
delivered edition also leaves a compact *digest*: per story its headline,
syllabus topic, must-remember facts and verified static GK. The weekly
revision (added to that weekday's edition) and the monthly PDF (on the 1st)
are built only from these digests, so they never depend on pruned records
and never contain anything that was not already checked and sent. Stored
static GK is checked again whenever it goes out (:func:`checked_gk`), so a
rule or retraction added later also cleans what was sent before it.
"""

from __future__ import annotations

import hashlib
from datetime import date, timedelta

from .analysis import standalone
from .config import SUBJECTS
from .enrichment import MAX_PER_STORY, gk_problem
from .questions import explanation_with_source, quizzable
from .render import GK_NOTE, OPTION_LABELS, bn_date, bn_month, bn_num, esc, link
from .util import normalize_text

WEEKDAYS = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
FACTS_PER_STORY = 3
# Every GK item the edition showed: the 30-day repeat rule must see them all.
GK_PER_STORY = MAX_PER_STORY


def _standalone(facts: list[str]) -> list[str]:
    """Facts that still read correctly a week later ("আজ", "তিনি" don't).
    Applied when reading too, so digests saved before this check are cleaned."""
    return [f for f in facts if isinstance(f, str) and standalone(f)]


def digest_story(story: dict) -> dict:
    note = story["analysis"]
    key_facts = [f for f in note.get("key_facts", []) if standalone(f["fact"])]
    facts = [f["fact"] for f in key_facts if f.get("prelims")] or [f["fact"] for f in key_facts][:2]
    gk = (note.get("static_gk") or [])[:GK_PER_STORY]
    return {
        "h": note["headline_bn"],
        "topic": note.get("syllabus_label") or note.get("syllabus_topic") or "",
        "subject": (note.get("categories") or [""])[0],
        "score": note.get("score", 0),
        "f": facts[:FACTS_PER_STORY],
        "g": [g["statement"] for g in gk],
        # The verified question and answers, parallel to "g": the weekly quiz
        # asks exactly what was checked, and the repeat rule can see them.
        "gq": [[g.get("question", ""), g.get("answer", ""), g.get("answer_en", "")] for g in gk],
        "q": note.get("likely_question", ""),
        "u": story.get("primary_url", ""),
        "src": story.get("primary_source", ""),
    }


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
    for i, statement in enumerate(s.get("g") or []):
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
    digests = state.setdefault("digest", {})
    digests[edition["date"]] = {"date": day, "stories": [digest_story(s) for s in stories]}
    cutoff = (date.fromisoformat(day) - timedelta(days=keep_days)).isoformat()
    for key in [k for k, v in digests.items() if (v.get("date") or "") < cutoff]:
        del digests[key]


def entries_between(state: dict, first: date, last: date) -> list[tuple[str, dict]]:
    """(date, story digest) for editions dated first..last, oldest first."""
    out = []
    for _key, d in sorted((state.get("digest") or {}).items(), key=lambda kv: (kv[1].get("date", ""), kv[0])):
        day = d.get("date", "")
        if first.isoformat() <= day <= last.isoformat():
            out.extend((day, s) for s in d.get("stories", []))
    return out


def is_weekly_day(day: date, weekday: str) -> bool:
    return bool(weekday) and WEEKDAYS[day.weekday()] == weekday


def top_entries(entries: list[tuple[str, dict]], n: int) -> list[tuple[str, dict]]:
    """The week's most important stories (by score), shown in date order."""
    best = sorted(entries, key=lambda e: -float(e[1].get("score") or 0))[:n]
    return sorted(best, key=lambda e: e[0])


def weekly_fact_pool(
    entries: list[tuple[str, dict]], limit: int = 40, today: date | None = None, lookup: dict | None = None
) -> list[dict]:
    """MCQ facts from the week's digests (verified when first sent): settled
    article facts, and GK items that still pass today's rules (``today``,
    default the newest entry's date) with the question their check verified.
    A story's event_id is its syllabus topic, so the story cap limits each
    topic (one week's quiz once had four ICJ/UN questions)."""
    if today is None:
        today = max((date.fromisoformat(day) for day, _s in entries), default=date.today())
    pool: list[dict] = []
    for depth in range(max(FACTS_PER_STORY, GK_PER_STORY)):
        for day, s in entries:
            topic = s.get("topic") or "w" + hashlib.sha256((day + s["h"]).encode("utf-8")).hexdigest()[:10]
            base = {
                "story": s["h"],
                "subject": s.get("subject") if s.get("subject") in SUBJECTS else "bangladesh_affairs",
                "event_id": topic,
                "url": s.get("u", ""),
                "source_name": s.get("src", ""),
                "year": day[:4],
                "published": day,
            }
            article = [{"fact": f, "evidence": f, "basis": "article"} for f in _standalone(s.get("f", [])) if quizzable(f)]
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
    for i, (day, s) in enumerate(entries, start=1):
        block = [f"<b>{bn_num(i)}. {esc(s['h'])}</b> <i>({bn_date(date.fromisoformat(day))})</i>"]
        block.extend(f"• {esc(f)}" for f in _standalone(s.get("f", [])))
        block.extend(f"• 📚 {esc(g[0])}" for g in checked_gk(s, last, lookup))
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
    by_subject: dict[str, list[tuple[str, dict]]] = {}
    for day, s in entries:
        by_subject.setdefault(s.get("subject") or "", []).append((day, s))
    body = [
        '<header class="masthead"><div><h1>মাসিক কারেন্ট অ্যাফেয়ার্স সংকলন</h1>'
        f'<div class="meta">{bn_month(month)} · {bn_num(len(entries))}টি খবর</div></div></header>',
        '<div class="notice info">প্রতিদিনের ব্রিফিংয়ে পাঠানো খবরের মনে রাখার তথ্য (প্রতিবেদন থেকে) ও 📚 প্রাসঙ্গিক সাধারণ জ্ঞান '
        f"({esc(GK_NOTE)})। গুরুত্বপূর্ণ তথ্য মূল সূত্রে মিলিয়ে নিন।</div>",
    ]
    order = [k for k in SUBJECTS if k in by_subject] + [k for k in by_subject if k not in SUBJECTS]
    for subject in order:
        body.append(f'<h2 class="section-title">{esc(SUBJECTS.get(subject, "অন্যান্য"))}</h2>')
        for day, s in by_subject[subject]:
            gk = "".join(f"<li>📚 {esc(g[0])}</li>" for g in checked_gk(s, today, lookup))
            items = "".join(f"<li>{esc(f)}</li>" for f in _standalone(s.get("f", []))) + gk
            source = f' · {link(s["u"], s.get("src") or "সূত্র")}' if s.get("u") else ""
            body.append(
                f'<section class="story"><h3>{esc(s["h"])}</h3>'
                f'<div class="tags">{bn_date(date.fromisoformat(day))} · {esc(s.get("topic", ""))}{source}</div>'
                f"<ul>{items}</ul></section>"
            )
    csp = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:"
    return (
        '<!doctype html><html lang="bn"><head><meta charset="utf-8">'
        f'<meta http-equiv="Content-Security-Policy" content="{csp}">'
        f"<title>মাসিক সংকলন — {bn_month(month)}</title><style>{css}</style></head><body>"
        + "\n".join(body) + "</body></html>"
    )
