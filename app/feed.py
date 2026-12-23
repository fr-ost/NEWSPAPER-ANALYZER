"""The public app feed: every edition sent on Telegram, as JSON, for the mobile app.

``python -m app feed`` writes, under ``feed/v1/``:

* ``editions/<key>.json``: one edition, laid out as the Telegram edition
  shows it (the stories' notes, the MCQs, the weekly revision);
* ``latest.json``: a copy of the newest daily edition, which the app opens on;
* ``index.json``: the archive, newest first, with a few headlines each.

The index carries ``updated_at`` (UTC; it moves only when something else in
it changes) and each edition's ``hash`` (of its file's bytes), so that a
phone can tell a stale mirror from a current one, and fetches an edition
again when, and only when, its file has changed: also one corrected by hand
long after its date.

Public data only: what the Telegram edition already shows. Nothing about
subscribers, deliveries or runs goes in, and the private (encrypted) state is
never read. The text comes from news articles and an AI model, so the app
must show it as plain text, never as HTML or Markdown.

Each part keeps its provenance, as the Telegram edition marks it: ``facts``
are from the report, ``claims`` sum up what somebody said and are not verified,
``why_it_matters`` and ``written_points`` are AI analysis, and ``gk`` is
background knowledge from the model, outside the report (``notes`` carries
the wording to show with each).

An edition goes in once its sending has started (status ``delivering``),
so one recipient whose Telegram send keeps failing doesn't hold it back; an
edition built and held for its send time (``ready``) never does.

The committed feed directory is the archive. An edition's file is written
once its stories are all in the state (a first run writes the editions of
the last ``state.retention_days``) and rewritten, if its content changed,
for REWRITE_DAYS after its date; after that it stays as written, as the
state's pruning of old articles could only take parts away (a source link,
the publication date). Writing is idempotent: a file whose content would not
change is not touched.

To correct a published edition by hand, change its file and set ``"rev": 2``
in it (3 the next time), then run ``python -m app feed`` and commit
``feed/``: a file whose ``rev`` is above 1 is never written over, and the new
hash in the index makes every phone fetch it again. Friday's revision and the
month's PDF take its texts too (revision.entries_between). A file with a slip
in it (broken JSON; a ``key`` or a ``date`` that isn't its name's; ``"2"`` for
2) stays as it is too, but out of the index, and the command then ends with an
error code.
"""

from __future__ import annotations

import hashlib
import json
import logging
import re
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Callable

from .config import SUBJECTS
from .enrichment import retracted
from .render import CLAIMS_NOTE, CLAIMS_TITLE, FOCUS_LABELS, FOOTER, GK_NOTE, bn_date, official_references
from .revision import gk_lookup, weekly_items
from .sources import Source
from .util import dhaka_time, group_figures, is_valid_http_url, normalize_text

log = logging.getLogger(__name__)

SCHEMA = 1
FEED_DIR = "v1"
# Edition keys as the pipeline makes them: the date, and "-m<n>" for the
# extra editions of that day. Anything else never becomes a file name.
KEY_RX = re.compile(r"\d{4}-\d{2}-\d{2}(?:-m(\d{1,3}))?")
INDEX_HEADLINES = 3
RELEASED = ("delivering", "delivered")  # edition statuses the feed carries
REWRITE_DAYS = 2
REVISION = "rev"  # in an edition's file: above 1, a person corrected it
# Wording the app shows with each part (the same as the Telegram edition).
NOTES = {
    "facts": "প্রতিবেদন থেকে",
    "claims": CLAIMS_NOTE,
    "analysis": "AI বিশ্লেষণ",
    "gk": GK_NOTE,
    "gk_mcq": "সাধারণ জ্ঞান, প্রতিবেদনের বাইরে",
    "excerpt_only": "শুধু সংক্ষিপ্তাংশ (excerpt) থেকে তৈরি — পূর্ণ প্রতিবেদন পাওয়া যায়নি।",
    "undated": "প্রকাশের তারিখ যাচাই করা যায়নি",
    "disclaimer": FOOTER,
}
# The Telegram edition's own HEADERS, for an app that wants the same labels.
LABELS = {
    "what_happened": "কী ঘটেছে",
    "whats_new": "নতুন কী",
    "prelims_facts": "প্রিলির জন্য মনে রাখুন",
    "other_facts": "আরও তথ্য",
    "claims": CLAIMS_TITLE,
    "why_it_matters": "বিসিএস-এ কেন গুরুত্বপূর্ণ",
    "written_points": "লিখিত উত্তরের পয়েন্ট",
    "gk": "প্রাসঙ্গিক সাধারণ জ্ঞান",
    "background": "পটভূমি",
    "likely_question": "সম্ভাব্য লিখিত প্রশ্ন",
    "official": "সংশ্লিষ্ট দপ্তরের ওয়েবসাইট",  # the body's own site, not the source of the news: nothing was checked there
    "syllabus": "সিলেবাস",
    "weekly": "সাপ্তাহিক রিভিশন",
    "mcqs": "আজকের অনুশীলনী",
}


def _text(value: object) -> str:
    return value.strip() if isinstance(value, str) else ""


def _texts(values: object) -> list[str]:
    return [t for t in (_text(v) for v in (values if isinstance(values, list) else [])) if t]


def _link(name: object, url: object) -> dict | None:
    """A source link, only for a well-formed http(s) URL from our own records."""
    if not is_valid_http_url(url if isinstance(url, str) else None):
        return None
    return {"name": _text(name) or url.strip(), "url": url.strip()}


def _subject(cat: object) -> dict:
    cat = cat if isinstance(cat, str) else ""
    return {"id": cat, "name": SUBJECTS.get(cat, "সাধারণ")}


def _day(value: object) -> str | None:
    try:
        return date.fromisoformat(value).isoformat() if isinstance(value, str) else None
    except ValueError:
        return None


def feed_story(n: int, story: dict, sources: list[Source]) -> dict:
    """One story as the Telegram edition shows it (render._story_section)."""
    note = story["analysis"]
    published = dhaka_time(story.get("published_at"))  # the date Bangladesh readers saw it
    facts = [f for f in note.get("key_facts") or [] if isinstance(f, dict) and _text(f.get("fact"))]
    claims = [c for c in note.get("attributed_claims") or [] if isinstance(c, dict) and _text(c.get("claim"))]
    written = _texts(note.get("written_points"))
    if not written:  # notes written before written_points existed
        written = _texts([note.get("written_angle"), note.get("causes_effects")])
    # A statement retracted since (enrichment.RETRACTED) goes out in no revision; the app builds its own from these.
    gk = [group_figures(_text(g.get("statement"))) for g in note.get("static_gk") or []
          if isinstance(g, dict) and _text(g.get("statement")) and not retracted(g["statement"])]
    links = [lk for lk in (_link(name, url) for name, url in story.get("links") or []) if lk]
    official = [lk for lk in (_link(name, url) for name, url in official_references(story, sources)) if lk]
    focus = note.get("exam_focus") if note.get("exam_focus") in FOCUS_LABELS else "prelims"
    return {
        "id": story["event_id"],
        "n": n,
        "headline": _text(note.get("headline_bn")),
        "subjects": [_subject(c) for c in note.get("categories") or [] if c in SUBJECTS] or [_subject("")],
        "focus": focus,
        "focus_label": FOCUS_LABELS[focus],
        "score": int(round(float(note.get("score") or 0))),
        "syllabus": _text(note.get("syllabus_label")) or None,
        "published": published.date().isoformat() if published and story.get("date_status") == "ok" else None,
        "excerpt_only": note.get("mode") == "excerpt_only",
        "what_happened": _text(note.get("what_happened")),
        "whats_new": _text(note.get("whats_new")) or None,
        "followup_of_date": _day((note.get("followup_of") or {}).get("date")) if _text(note.get("whats_new")) else None,
        "facts": [{"text": _text(f["fact"]), "prelims": bool(f.get("prelims"))} for f in facts],
        "claims": [{"by": _text(c.get("attributed_to")), "text": _text(c["claim"])} for c in claims],
        "why_it_matters": _text(note.get("why_it_matters")) or None,
        "written_points": written,
        "gk": gk,
        "background": None if gk else (_text(note.get("background_context")) or None),
        "likely_question": _text(note.get("likely_question")) or None,
        "sources": links,
        "official": official,
    }


def _event_id(value: object) -> str | None:
    """An event's id; None for the made-up id ("w...") of a weekly entry without one."""
    return value if isinstance(value, str) and value.startswith("ev_") else None


def feed_mcq(n: int, q: dict) -> dict:
    basis = "gk" if q.get("basis") == "gk" else "article"
    return {
        "n": n,
        "question": _text(q.get("question")),
        "options": [_text(o) for o in q.get("options") or []],
        "answer": int(q["answer_index"]),
        "explanation": _text(q.get("explanation")) or None,
        "subject": _subject(q.get("subject")),
        "basis": basis,
        "source": _link(q.get("source_name"), q.get("source_url")),
        "story_id": _event_id(q.get("source_story_id")) or _event_id(q.get("source_event_id")),
    }


def _valid_mcq(q: object) -> bool:
    if not isinstance(q, dict) or not _text(q.get("question")):
        return False
    options = q.get("options")
    idx = q.get("answer_index")
    if not (isinstance(options, list) and len(options) == 4 and len({normalize_text(_text(o)) for o in options} - {""}) == 4
            and isinstance(idx, int) and not isinstance(idx, bool) and 0 <= idx < 4):
        return False
    # A question on a statement retracted since: "In which year was Bangladesh Bank founded?"
    return not (q.get("basis") == "gk" and retracted(" ".join([_text(q["question"]), _text(options[idx]), _text(q.get("explanation"))])))


def feed_weekly(weekly: dict, ed_date: date, lookup: dict) -> dict | None:
    """The weekly revision as the Telegram edition shows it (render_weekly)."""
    entries = [tuple(e) for e in weekly.get("entries") or [] if isinstance(e, (list, tuple)) and len(e) == 2 and isinstance(e[1], dict)]
    first = _day(weekly.get("from"))
    if not entries or not first:
        return None
    items = []
    for day, s, facts, gk in weekly_items(entries, ed_date, lookup):
        days = s.get("days")
        items.append({
            "headline": _text(s.get("h")),
            "date": _day(day),
            "days": days if isinstance(days, int) and not isinstance(days, bool) and days > 1 else 1,
            "subject": _subject(s.get("subject")),
            "facts": facts,
            "gk": gk,
            "source": _link(s.get("src"), s.get("u")),
            "story_id": _event_id(s.get("eid")) or _event_id(s.get("thread")),
        })
    mcqs = [q for q in weekly.get("mcqs") or [] if _valid_mcq(q)]
    return {"from": first, "to": ed_date.isoformat(), "items": items, "mcqs": [feed_mcq(i, q) for i, q in enumerate(mcqs, start=1)]}


def _released(key: str, ed: object) -> bool:
    """Sending has started (or finished), and it is not a dry run."""
    return bool(KEY_RX.fullmatch(key)) and isinstance(ed, dict) and ed.get("status") in RELEASED and not ed.get("dry_run")


def edition_feed(state: dict, key: str, sources: list[Source], story_for_event: Callable[[dict], dict], articles_of: Callable[[dict], list]) -> dict | None:
    """An edition as feed JSON; None when it can't be built whole (not sent,
    a dry run, no stories, or a story no longer in state)."""
    ed = (state.get("editions") or {}).get(key)
    if not _released(key, ed):
        return None
    ids = ed.get("story_event_ids") or []
    events = [(state.get("events") or {}).get(eid) for eid in ids]
    if not ids or not all(isinstance(ev, dict) and ev.get("analysis") and articles_of(ev) for ev in events):
        return None
    ed_date = date.fromisoformat(_day(ed.get("edition_date")) or key[:10])
    stories = [feed_story(i, story_for_event(ev), sources) for i, ev in enumerate(events, start=1)]
    mcqs = [q for q in ed.get("mcqs") or [] if _valid_mcq(q)]
    extra = "-m" in key
    weekly = feed_weekly(ed["weekly"], ed_date, gk_lookup(state)) if isinstance(ed.get("weekly"), dict) else None
    title = "বিসিএস ব্রিফিং: অতিরিক্ত আপডেট" if extra else "বিসিএস দৈনিক ব্রিফিং"
    return {
        "schema": SCHEMA,
        "key": key,
        "date": ed_date.isoformat(),
        "date_bn": bn_date(ed_date),
        "kind": "extra" if extra else "daily",
        "title": title,
        "delivered_at": ed.get("delivered_at") if isinstance(ed.get("delivered_at"), str) else None,
        "partial_reasons": _texts(ed.get("partial_reasons")),
        "notes": NOTES,
        "labels": LABELS,
        "stories": stories,
        "mcqs": [feed_mcq(i, q) for i, q in enumerate(mcqs, start=1)],
        "weekly": weekly,
    }


def _dump(data: dict) -> str:
    return json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n"


def _write_if_changed(path: Path, text: str) -> bool:
    try:
        if path.read_text(encoding="utf-8") == text:
            return False
    except (OSError, UnicodeDecodeError):
        pass
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    tmp.replace(path)
    return True


def _edition_file(root: Path, key: str) -> Path:
    return root / FEED_DIR / "editions" / f"{key}.json"


def _edition_in(path: Path) -> tuple[bytes, dict]:
    """A file of the archive and what it holds. A ValueError says why it isn't
    the edition it is named after: somebody's slip in correcting it, since this
    module writes whole files only."""
    if not KEY_RX.fullmatch(path.stem):
        raise ValueError("its name is no edition's key")
    raw = path.read_bytes()
    data = json.loads(raw.decode("utf-8"))
    if not isinstance(data, dict) or data.get("key") != path.stem:
        raise ValueError("its key isn't its name")
    # The app keeps the editions by day: one that names another's would stand in its place.
    if data.get("date") != path.stem[:10]:
        raise ValueError(f"its date isn't its key's day but {data.get('date')!r}")
    rev = data.get(REVISION, 1)
    if not isinstance(rev, int) or isinstance(rev, bool):
        raise ValueError(f"its {REVISION} is no whole number but {rev!r}")
    return raw, data


def corrected_file(root: Path, key: str) -> dict | None:
    """The edition's file under ``root`` (feed/), if a person has corrected it
    (see the module's note)."""
    try:
        data = _edition_in(_edition_file(root, key))[1] if KEY_RX.fullmatch(key) else {}
    except (OSError, ValueError):
        return None
    return data if data.get(REVISION, 1) > 1 else None


def _changed_by_hand(path: Path) -> bool:
    """Also with a slip in it: the index leaves such a file out and the command
    ends with an error, instead of the correction being lost."""
    try:
        return _edition_in(path)[1].get(REVISION, 1) > 1
    except (OSError, ValueError):
        return True


def edition_order(key: str) -> tuple[str, int]:
    """Oldest first: by date, then the day's extra editions in turn."""
    m = KEY_RX.fullmatch(key)
    return (key[:10], int(m.group(1)) if m and m.group(1) else 0)


def _summary(key: str, data: dict) -> dict:
    stories = data.get("stories") if isinstance(data.get("stories"), list) else []
    return {
        "key": key,
        "date": data["date"],
        "date_bn": data.get("date_bn"),
        "kind": data["kind"],
        "stories": len(stories),
        "mcqs": len(data.get("mcqs") or []),
        "weekly": bool(data.get("weekly")),
        "headlines": [s.get("headline") for s in stories[:INDEX_HEADLINES]],
    }


def load_public_state(path: Path) -> dict:
    """The saved state without its private part (state.private.enc is never
    read), for reading only: nothing here saves it."""
    from .state import StateError, migrate, validate

    try:
        raw = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, ValueError) as exc:
        raise StateError(f"Cannot read {Path(path).name}: {type(exc).__name__}") from exc
    if not isinstance(raw, dict):
        raise StateError("State root is not an object")
    raw.pop("private", None)
    raw["subscribers"] = {}  # not needed, and kept out of reach
    return validate(migrate(raw))


# Cloudflare Pages response headers (feed/_headers). Each path gets one
# Cache-Control (Pages joins repeated headers): the index and the latest
# edition are always revalidated; an edition, once out, rarely changes.
HEADERS_FILE = """/*
  Access-Control-Allow-Origin: *
  X-Content-Type-Options: nosniff
/v1/latest.json
  Cache-Control: public, max-age=0, must-revalidate
/v1/index.json
  Cache-Control: public, max-age=0, must-revalidate
/v1/editions/*
  Cache-Control: public, max-age=3600
"""


# Without a 404 page Cloudflare Pages answers a missing path with 200 and the
# site's first page (its single-page-app fallback).
NOT_FOUND_FILE = "404\n"


def _dated(path: Path, doc: dict, now: datetime) -> dict:
    """``doc`` with ``updated_at``: now if anything else in it changed, else
    the time already in the file."""
    try:
        old = json.loads(path.read_text(encoding="utf-8"))
        kept = old.pop("updated_at")
        if isinstance(kept, str) and old == doc:
            return {"schema": doc["schema"], "updated_at": kept, **doc}
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        pass
    return {"schema": doc["schema"], "updated_at": now.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), **doc}


def write_feed(
    state: dict,
    root: Path,
    sources: list[Source],
    story_for_event: Callable[[dict], dict],
    articles_of: Callable[[dict], list],
    today: date | None = None,
    now: datetime | None = None,
    app: dict | None = None,
) -> dict:
    """Write the feed under ``root`` (feed/) and return what changed:
    ``created`` lists the editions whose file is new (what the app's push
    announces), ``written`` those created or rewritten, ``left_out`` the files
    of the archive that couldn't go into the index. ``today``
    (Bangladesh date) keeps files older than REWRITE_DAYS as they are;
    without it every edition that can be built is rewritten. ``app``: what
    config/app.json tells the installed apps (app/app_config.py)."""
    base = root / FEED_DIR
    written, created, unavailable = [], [], 0
    for key in sorted(state.get("editions") or {}, key=edition_order):
        ed = state["editions"][key]
        if not _released(key, ed):
            continue
        if not ed.get("story_event_ids"):
            continue  # a day without relevant news: nothing to read
        path = _edition_file(root, key)
        if today is not None and path.exists() and (today - date.fromisoformat(key[:10])).days > REWRITE_DAYS:
            continue  # kept as written
        if path.exists() and _changed_by_hand(path):
            log.info("Feed: edition %s was corrected by hand; kept as it is", key)
            continue
        try:
            data = edition_feed(state, key, sources, story_for_event, articles_of)
        except Exception as exc:  # one damaged edition never stops the others
            log.warning("Feed: edition %s left as it was (%s: %s)", key, type(exc).__name__, exc)
            data = None
        if data is None:
            unavailable += 1  # its stories have left the state: a file written earlier stays
            continue
        new = not path.exists()
        if _write_if_changed(path, _dump(data)):
            written.append(key)
            if new:
                created.append(key)
    # The archive: every edition file, also those whose stories have left the state.
    summaries: list[dict] = []
    left_out: list[str] = []
    folder = base / "editions"
    for path in sorted(folder.glob("*.json")) if folder.is_dir() else []:
        try:
            raw, data = _edition_in(path)
            summaries.append({**_summary(path.stem, data), "hash": hashlib.sha256(raw).hexdigest()[:16], "bytes": len(raw)})
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
            log.warning("Feed: %s left out of the index (%s: %s)", path.name, type(exc).__name__, exc)
            left_out.append(path.name)
    summaries.sort(key=lambda s: edition_order(s["key"]), reverse=True)
    changed = list(written)
    # The app opens on the newest daily edition; an extra one is in the index.
    latest = next((s["key"] for s in summaries if s["kind"] == "daily"), summaries[0]["key"] if summaries else None)
    if latest:
        text = (folder / f"{latest}.json").read_text(encoding="utf-8")
        if _write_if_changed(base / "latest.json", text):
            changed.append("latest")
        index = {"schema": SCHEMA, "latest": latest, **({"app": app} if app else {}), "editions": summaries}
        if _write_if_changed(base / "index.json", _dump(_dated(base / "index.json", index, now or datetime.now(timezone.utc)))):
            changed.append("index")
        if _write_if_changed(root / "_headers", HEADERS_FILE):
            changed.append("_headers")
        if _write_if_changed(root / "404.html", NOT_FOUND_FILE):
            changed.append("404")
    return {
        "written": written, "created": created, "unavailable": unavailable, "left_out": left_out, "changed": changed,
        "editions": len(summaries), "latest": latest, "today": today.isoformat() if today else None,
    }
