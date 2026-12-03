"""Stage C: lightweight relevance screening of candidate events.

Candidates are given short ids (c1, c2, ...) that map to our own event ids.
Anything the model returns that does not match a candidate is ignored, so a
hallucinated or injected id can never select an unrelated story.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field

from .config import SUBJECTS
from .grounding import clean_model_text
from .llm import InvalidResponseError, LLMClient, LLMRequest
from .prompts import SCREENING_SYSTEM, screening_prompt
from .util import one_of

log = logging.getLogger(__name__)

DECISIONS = {"select", "maybe", "reject"}
EXAM_FOCUS = {"prelims", "written", "both", "none"}
MAX_EXCERPT_FOR_SCREENING = 500
# What a candidate adds to a story already sent (see RECENT_RULES). Only the
# first group is a new development; reactions, demands and recaps are not.
# "milestone" is a project or mission reaching its next stage (a test,
# commissioning, opening, launch or landing), which the priority anchors rate
# 7-8: without it Rooppur's second grid test after its first grid supply had
# no fitting kind and was rejected as a repeat.
NEW_DEVELOPMENTS = frozenset(
    {"decision", "law_passed", "agreement_signed", "court_ruling", "official_data", "final_outcome", "appointment", "milestone"}
)
DEVELOPMENT_KINDS = NEW_DEVELOPMENTS | {"reaction", "demand", "negotiation_ongoing", "analysis", "recap"}
# A repeat this important that code rejects is logged, so a mislabelled
# development_kind shows in the run log.
LOG_REPEAT_FROM_PRIORITY = 8
# A "select" below this priority is not worth an analysis call.
SELECT_MIN_PRIORITY = 5
# Science and environment news rarely gets the priority of policy news, so a
# "maybe" on those topics is analysed from this priority.
SCI_ENV_TOPICS = ("sci_", "env_")
SCI_ENV_MAYBE_MIN_PRIORITY = 6


@dataclass
class ScreeningOutcome:
    decisions: dict[str, dict] = field(default_factory=dict)  # event_id -> decision record
    merges: list[tuple[str, str]] = field(default_factory=list)
    invalid_items: int = 0
    unscreened: list[str] = field(default_factory=list)  # event ids without a valid result


def build_candidates(events: list[dict]) -> tuple[list[dict], dict[str, str]]:
    """``events`` items need event_id, title, excerpt, source_name, published_at."""
    candidates, id_map = [], {}
    for i, ev in enumerate(events, start=1):
        cid = f"c{i}"
        id_map[cid] = ev["event_id"]
        candidates.append(
            {
                "id": cid,
                "title": ev["title"],
                "excerpt": (ev.get("excerpt") or "")[:MAX_EXCERPT_FOR_SCREENING],
                "source": ev.get("source_name", ""),
                "published": ev.get("published_at") or "unknown",
            }
        )
    return candidates, id_map


def build_recent(recent: list[dict]) -> tuple[list[dict], dict[str, dict]]:
    """Short ids (r1, r2, ...) for stories already sent; see ``validate_screening``."""
    shown, rmap = [], {}
    for i, r in enumerate(recent, start=1):
        rid = f"r{i}"
        rmap[rid] = r
        shown.append(
            {"id": rid, "sent": r.get("date", ""), "headline": r.get("headline", ""), "title": r.get("title", ""), "hook": r.get("hook", "")}
        )
    return shown, rmap


def validate_screening(
    raw: object,
    id_map: dict[str, str],
    profile=None,
    maybe_min_priority: float = 7,
    recent_map: dict[str, dict] | None = None,
) -> ScreeningOutcome:
    """Validate model output. With a syllabus ``profile``, code enforces the
    selection policy: rejected story types, missing/unknown syllabus topics,
    "select" below SELECT_MIN_PRIORITY and low-priority "maybe" items are
    rejected whatever the model decided.
    With ``recent_map`` (already-sent stories by short id), a candidate the
    model marks as a repeat of one of them is rejected unless it names a new
    development of a kind in NEW_DEVELOPMENTS; a genuine follow-up records
    what it follows up."""
    if isinstance(raw, list):
        raw = {"results": raw}
    if not isinstance(raw, dict) or not isinstance(raw.get("results"), list):
        raise InvalidResponseError("Screening response lacks a 'results' list")
    out = ScreeningOutcome()
    seen: set[str] = set()
    for item in raw["results"]:
        if not isinstance(item, dict):
            out.invalid_items += 1
            continue
        cid = item.get("id")
        if not isinstance(cid, str) or cid not in id_map or cid in seen:
            out.invalid_items += 1
            continue
        decision = item.get("decision")
        if not one_of(decision, DECISIONS):
            out.invalid_items += 1
            continue
        seen.add(cid)
        categories = [c for c in item.get("categories") or [] if isinstance(c, str) and c in SUBJECTS]
        priority = item.get("priority")
        if isinstance(priority, bool) or not isinstance(priority, (int, float)):
            priority = 5
        focus = item.get("exam_focus") if one_of(item.get("exam_focus"), EXAM_FOCUS) else "none"
        priority = max(0.0, min(10.0, float(priority)))
        record = {
            "decision": decision,
            "categories": list(dict.fromkeys(categories))[:2],
            "rationale": clean_model_text(item.get("rationale"), 300),
            "exam_focus": focus,
            "priority": priority,
        }
        if profile is not None:
            story_type = item.get("story_type") if one_of(item.get("story_type"), profile.story_types) else "other_low_value"
            topic = item.get("topic") if one_of(item.get("topic"), profile.topics) else None
            # Always stored ("" when missing or invalid): a screening without the
            # key predates the field and keeps the old follow-up exemption.
            kind = item.get("development_kind") if one_of(item.get("development_kind"), DEVELOPMENT_KINDS) else ""
            record.update(
                story_type=story_type, topic=topic, exam_hook=clean_model_text(item.get("exam_hook"), 200), development_kind=kind
            )
            forced = None
            repeat = (recent_map or {}).get(item.get("repeat_of")) if isinstance(item.get("repeat_of"), str) else None
            new_dev = clean_model_text(item.get("new_development"), 200)
            developed = bool(new_dev) and kind in NEW_DEVELOPMENTS
            sci_env = (topic or "").startswith(SCI_ENV_TOPICS)
            maybe_floor = min(maybe_min_priority, SCI_ENV_MAYBE_MIN_PRIORITY) if sci_env else maybe_min_priority
            if repeat is not None and developed:
                record.update(followup_of={k: repeat.get(k) for k in ("event_id", "date", "headline")}, new_development=new_dev)
            if repeat is not None and not developed:
                forced = f"repeat of a story sent on {repeat.get('date', '?')}"
                if new_dev:
                    forced += f" ({kind or 'unnamed'} is not a new development)"
            elif story_type in profile.rejected_types:
                forced = f"story type {story_type}"
            elif topic is None:
                forced = "no syllabus topic"
            elif decision == "select" and priority < SELECT_MIN_PRIORITY:
                forced = f"weak select (priority {priority:g})"
            elif decision == "maybe" and priority < maybe_floor:
                forced = f"weak maybe (priority {priority:g})"
            if forced and decision != "reject":
                record["decision"] = "reject"
                record["forced_reject"] = forced
                if repeat is not None and priority >= LOG_REPEAT_FROM_PRIORITY:
                    log.info("Screening rejected a priority-%g story as a %s: %s | development named: %s",
                             priority, forced, record["exam_hook"] or id_map[cid], new_dev or "none")
        out.decisions[id_map[cid]] = record
        for other in item.get("same_event_as") or []:
            if isinstance(other, str) and other in id_map and other != cid:
                out.merges.append((id_map[cid], id_map[other]))
    out.unscreened = [eid for cid, eid in id_map.items() if cid not in seen]
    return out


def screen_events(
    client: LLMClient,
    events: list[dict],
    batch_size: int,
    profile=None,
    maybe_min_priority: float = 7,
    recent: list[dict] | None = None,
) -> ScreeningOutcome:
    """Screen events in batches. Quota errors propagate after earlier batches
    are merged into the returned outcome via the ``partial`` attribute.

    ``recent``: stories already sent (dicts with event_id, date, headline,
    title) so the model can flag repeats; see ``validate_screening``."""
    total = ScreeningOutcome()
    shown_recent, recent_map = build_recent(recent or [])
    for start in range(0, len(events), batch_size):
        batch = events[start : start + batch_size]
        candidates, id_map = build_candidates(batch)
        request = LLMRequest(
            task="screening",
            system=SCREENING_SYSTEM,
            prompt=screening_prompt(candidates, profile, shown_recent),
            payload={"candidates": candidates, "recent": shown_recent},
            max_output_tokens=8192,
        )
        try:
            raw = client.generate_json(request)
            outcome = validate_screening(raw, id_map, profile, maybe_min_priority, recent_map)
        except Exception as exc:
            exc.partial = total  # type: ignore[attr-defined]
            raise
        total.decisions.update(outcome.decisions)
        total.merges.extend(outcome.merges)
        total.invalid_items += outcome.invalid_items
        total.unscreened.extend(outcome.unscreened)
        if outcome.invalid_items:
            log.warning("Screening ignored %d invalid/unknown items", outcome.invalid_items)
    return total
