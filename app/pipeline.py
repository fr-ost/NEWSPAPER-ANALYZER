"""Daily edition pipeline: collect → group → screen → analyse → rank → MCQ →
render → deliver, with a state checkpoint after every stage and story.

Idempotency rules:
- The scheduled run makes one edition per Asia/Dhaka date and never re-sends it.
- A manual run (``manual=True``) always makes an extra edition with whatever
  is new since the last one; stories already sent are never repeated.
- An edition is rendered once and its chunks stored before sending. Delivery
  is tracked per subscriber and per chunk; a retry sends only the chunks a
  subscriber has not yet received.
- Completed analyses are stored and never recomputed.
- Failed stories are retried at most ``max_attempts_per_story`` times;
  quota exhaustion does not count as an attempt.
"""

from __future__ import annotations

import hashlib
import json
import logging
import re
import threading
import time
import uuid
from collections import Counter
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from pathlib import Path
from urllib.parse import urlsplit

from .analysis import AnalysisInput, AnalysisRejected, analyse, close_facts
from .collector import FeedItem, SourceReport, collect, load_fixture_items
from .config import Settings
from .deduplicator import assign_events, distinctive_numbers, merge_groups, same_story, title_signature
from .enrichment import MEMORY_DAYS as GK_MEMORY_DAYS
from .enrichment import enrich_static_gk, gk_problem
from .extractor import FULL, Extraction, choose_analysis_input
from .feed import corrected_file
from .llm import (
    FallbackClient,
    InvalidResponseError,
    LLMClient,
    LLMError,
    PermanentLLMError,
    QuotaExhaustedError,
    TransientLLMError,
    calls_fit,
)
from .privacy import masked
from .questions import as_quiz_poll, asked_before, generate_mcqs, generate_mcqs_from_pool, recent_mcqs, record_mcqs
from .render import NAME, PDF_CSS, bn_date, bn_month, esc, feedback_poll, render_edition, render_failure_notice, render_pdf_html
from .revision import (
    digest_links,
    digest_story,
    entries_between,
    gk_lookup,
    is_weekly_day,
    previous_month,
    record_digest,
    render_monthly_pdf_html,
    render_weekly,
    sent_gk,
    top_entries,
    weekly_fact_pool,
)
from .scoring import EventMatcher, can_fill_reserve, event_signature, note_signature, rank_stories
from .screening import NEW_DEVELOPMENTS, screen_events
from .sources import Source
from .state import StateStore
from .syllabus import SyllabusProfile, load_syllabus
from .subscribers import active_subscribers, deactivate, ensure_structures, sync_subscribers, welcome_text
from .telegram_delivery import TelegramClient, TelegramError, chunk_sections
from .util import get_tz, iso, jaccard, normalize_text, one_of, parse_iso, sha256, utcnow

log = logging.getLogger(__name__)

DECISION_RANK = {"select": 2, "maybe": 1, "reject": 0}
MAX_SCREENING_ATTEMPTS = 3
MAX_LINKS_PER_STORY = 4
# Delivery: one by one up to this many recipients per message, then parallel.
PARALLEL_FROM = 10
# Save delivery progress after this many confirmed messages (a crash resends
# at most these).
CHECKPOINT_EVERY = 25
# A feed problem is mentioned in the edition after this many failed reads in a
# row that also span this many hours: the overnight wait reads the feeds every
# couple of hours, so a count alone would flag a short outage. A day, less a
# margin because the daily build's start time varies by a few minutes.
SOURCE_FAILURE_ALERT = 3
SOURCE_FAILURE_ALERT_HOURS = 23
# Stories delivered within this many days are shown to screening so repeats
# of them are rejected (genuine follow-ups with a new development are kept).
RECENT_DAYS = 7
MAX_RECENT = 60
# A story whose headline shares this much of its wording (Jaccard) with one
# sent in the last RECENT_DAYS days is a repeat, whatever its syllabus topic.
HEADLINE_REPEAT = 0.5
# selection.max_stories_per_topic_week counts the editions of this many days,
# the edition's own date included.
TOPIC_WEEK_DAYS = 7
# Analysis queue: a candidate that is the same event, on the same screening
# topic, as a story analysed or sent within this many hours costs no analysis
# call. A skipped story can never be sent, so the queue wants more than the
# ranking does: the shared rare words must include title words
# (scoring.TITLE_SHARED_TO_SKIP) and the topic must agree (across topics,
# shared rare words linked "New Zealand PM Luxon loses majority" to "PM orders
# third-party assessment of project costs"). Two reports waiting in the same
# run are both analysed: the ranking keeps the better-scored one, and the
# lost-before rule keeps the other out the next day. A Bengali and an English
# report share no title word, so a late second report in the other language
# costs one call; screening's "Recently sent" block is the check against it.
ANALYSED_RECENTLY_HOURS = 48
# One analysis call each is kept for the best item on these topic families
# (screening priority >= the minimum): they rank low on priority but are
# full prelims subjects.
RESERVED_ANALYSIS_TOPICS = ("sci_", "env_")
RESERVED_ANALYSIS_MIN_PRIORITY = 5
# Ranking points lost by a story that already competed in the last delivered
# edition and lost (it would otherwise come back a day late). One that is the
# same event as a story sent there is dropped instead.
LOST_BEFORE_PENALTY = 6
# Thin day: extra analysis calls per missing story (analysis.topup_max_analyses
# caps them). About half of the priority-6 candidates pass the analysis, and
# some of those are the same event or topic as a pick.
TOPUP_CALLS_PER_STORY = 3

ArticleFetcher = Callable[[str], Extraction]
PdfBuilder = Callable[[str], bytes]  # HTML -> PDF bytes


def _timestamp(value: str | None) -> float:
    """Seconds since the epoch for a stored ISO time (0 when missing)."""
    dt = parse_iso(value)
    return dt.timestamp() if dt else 0.0


def _priority(ev: dict) -> float:
    return (ev.get("screening") or {}).get("priority", 0)


def _screen_topic(ev: dict) -> str:
    return (ev.get("screening") or {}).get("topic") or ""


def _accepted_followup(screening: dict) -> bool:
    """Screening let it through as a follow-up with a real development
    (NEW_DEVELOPMENTS); screenings made before development_kind existed keep
    the old blanket exemption."""
    if not screening.get("followup_of"):
        return False
    return "development_kind" not in screening or one_of(screening["development_kind"], NEW_DEVELOPMENTS)


@dataclass
class RunResult:
    outcome: str
    edition_date: str
    stories: int = 0
    mcqs: int = 0
    partial: bool = False
    llm_calls: int = 0
    llm_usage: dict = field(default_factory=dict)
    estimated_cost_usd: float = 0.0
    errors: list[str] = field(default_factory=list)
    output_path: Path | None = None

    @property
    def ok(self) -> bool:
        return self.outcome in {"delivered", "already_delivered", "dry_run", "failure_notified", "no_subscribers", "prepared", "nothing_new"}


class Pipeline:
    def __init__(
        self,
        settings: Settings,
        sources: list[Source],
        store: StateStore,
        llm: LLMClient | FallbackClient,
        article_fetcher: ArticleFetcher,
        feed_fetcher=None,
        telegram: TelegramClient | None = None,
        dry_run: bool = False,
        offline_feed_dir: Path | None = None,
        pdf_builder: PdfBuilder | None = None,
        profile: SyllabusProfile | None = None,
        app_feed: Path | None = None,
    ):
        self.s = settings
        self.sources = sources
        self.sources_by_id = {src.id: src for src in sources}
        self.store = store
        self.llm = llm
        self.fetch_article = article_fetcher
        self.feed_fetcher = feed_fetcher
        self.telegram = telegram
        self.dry_run = dry_run
        self.offline_feed_dir = offline_feed_dir
        self.pdf_builder = pdf_builder
        self.app_feed = app_feed  # feed/, where a person may have corrected an edition since it was sent
        self.profile = profile or load_syllabus(settings.config_dir)
        self._title_filters = [re.compile(p, re.I) for p in settings.filters.exclude_title_patterns]
        unknown = sorted(set(settings.screening.max_candidates_per_source) - set(self.sources_by_id))
        if unknown:
            log.warning("screening.max_candidates_per_source names unknown sources (ignored): %s", unknown)
        self.prefiltered = 0
        self.close_facts = self.bengali_facts = 0  # in this run's edition (_count_close_facts)
        self.analyses_done = 0  # analysis calls this run (analysis.max_analyses_per_run)
        self._attempted: set[str] = set()  # events analysed (or tried) this run
        self.screen_stats: dict[str, int] = {}
        self._pdf_cache: dict[str, bytes | None] = {}
        self.state: dict = {}
        self.errors: list[str] = []
        self.llm_stop_reason: str | None = None  # "quota" | "permanent: ..." when the model became unusable
        self.screening_incomplete = False
        self._started = time.monotonic()
        self._hold_until: datetime | None = None

    # ------------------------------------------------------------------ helpers
    def _save(self) -> None:
        self.store.save(self.state)

    def _error(self, msg: str) -> None:
        msg = self.s.secrets.redact(msg)
        log.warning(msg)
        self.errors.append(msg)

    def _fresh(self, dt_value: str | None, now: datetime) -> bool:
        dt = parse_iso(dt_value)
        return dt is not None and dt >= now - timedelta(hours=self.s.edition.freshness_hours)

    def _event_time(self, ev: dict) -> str | None:
        """Newest known publication time, else first-seen time."""
        times = []
        for aid in ev["article_ids"]:
            art = self.state["articles"].get(aid)
            if art:
                times.append(art.get("published_at") or art.get("retrieved_at"))
        times = [t for t in times if t]
        return max(times) if times else ev.get("created_at")

    def _articles_of(self, ev: dict) -> list[dict]:
        arts = [self.state["articles"][a] for a in ev["article_ids"] if a in self.state["articles"]]
        # Primary article: one we may fetch, then the richest excerpt.
        def key(a: dict):
            src = self.sources_by_id.get(a["source_id"])
            return (0 if src and src.fetch_articles else 1, -len(a.get("excerpt", "")), a["id"])

        return sorted(arts, key=key)

    # ------------------------------------------------------------------ run
    def run(self, now: datetime | None = None, edition_date: date | None = None, manual: bool = False, hold_until: datetime | None = None) -> RunResult:
        """Build and deliver an edition.

        ``hold_until``: build everything now but don't send before this time
        (UTC). A later run (the 08:00 delivery trigger) sends the stored edition.
        """
        now = now or utcnow()
        self._started = time.monotonic()
        self._hold_until = hold_until
        tz = get_tz(self.s.edition.timezone)
        ed_date = edition_date or now.astimezone(tz).date()
        key = ed_date.isoformat()
        self.state = self.store.load()
        run_record = {"run_id": uuid.uuid4().hex[:10], "started_at": iso(now), "edition_date": key, "dry_run": self.dry_run, "manual": manual}
        if self.store.recovered:
            self._error("State had to be recovered or reset; duplicate protection may be weaker for this run")
        result = RunResult(outcome="failed", edition_date=key)
        try:
            result = self._run(now, ed_date, key, manual)
            if result.outcome == "delivered" and "-m" not in result.edition_date:
                self._owner_report(ed_date)
        except Exception as exc:
            self._error(f"Unexpected error: {type(exc).__name__}: {exc}")
            result = RunResult(outcome="failed", edition_date=key)
            raise
        finally:
            result.errors = self.errors
            result.llm_calls = self.llm.calls_made
            result.llm_usage = self.llm.usage()
            result.estimated_cost_usd = self._estimated_cost(result.llm_usage)
            run_record.update(
                edition_date=result.edition_date,  # a manual run's own key (<date>-mN)
                llm_usage=result.llm_usage,
                estimated_cost_usd=result.estimated_cost_usd,
                providers_disabled=dict(getattr(self.llm, "disabled", {})),
                finished_at=iso(utcnow()),
                outcome=result.outcome,
                stories=result.stories,
                mcqs=result.mcqs,
                partial=result.partial,
                llm_calls=self.llm.calls_made,
                prefiltered=self.prefiltered,
                close_facts=self.close_facts,
                bengali_facts=self.bengali_facts,
                errors=self.errors[-20:],
            )
            self.state.setdefault("runs", []).append(run_record)
            self.store.prune(self.state, now)
            self._save()
        return result

    def collect_only(self, now: datetime | None = None) -> dict:
        """Between briefings: read the feeds into state (no AI calls) and
        answer /start messages. Feeds only show their newest items, so
        collecting several times a day is what lets the morning edition choose
        from the whole day's news."""
        now = now or utcnow()
        self.state = self.store.load()
        self._sync_subscribers(now)
        before = len(self.state["articles"])
        reports = self._collect(now)
        stats = {
            "at": iso(now),
            "new_articles": len(self.state["articles"]) - before,
            "prefiltered": self.prefiltered,
            "sources_ok": sum(1 for r in reports if r.ok),
            "sources_failed": [r.source_id for r in reports if not r.ok],
        }
        self.state.setdefault("collection", {}).update(last_at=iso(now), last=stats)
        self.store.prune(self.state, now)
        self._save()
        return stats

    def _estimated_cost(self, usage: dict) -> float:
        """Rough OpenAI spend for this run from reported tokens (Gemini free tier = 0)."""
        u = usage.get("openai")
        if not u:
            return 0.0
        cfg = self.s.llm
        cached = min(u.get("cached_input_tokens", 0), u["input_tokens"])
        cost = (
            (u["input_tokens"] - cached) / 1e6 * cfg.openai_usd_per_million_input
            + cached / 1e6 * cfg.openai_usd_per_million_cached_input
            + u["output_tokens"] / 1e6 * cfg.openai_usd_per_million_output
        )
        return round(cost, 4)

    def _model_notices(self) -> list[str]:
        if getattr(self.llm, "fallback_used", False):
            primary = self.llm.provider_names[0]
            return [f"আজ {primary} সাময়িকভাবে ব্যবহার করা যায়নি, তাই কিছু বা সব বিশ্লেষণ বিকল্প মডেল দিয়ে করা হয়েছে।"]
        return []

    def _sync_subscribers(self, now: datetime) -> None:
        ensure_structures(self.state)
        if self.dry_run or self.telegram is None:
            return
        try:
            sync_subscribers(
                self.telegram, self.state, self.s.invite_code, self.s.telegram.max_subscribers, now, welcome_text(self.s.telegram.channel_id)
            )
        except TelegramError as exc:
            self._error(f"Could not read new subscribers this run: {exc}")
        self._save()

    def _run(self, now: datetime, ed_date: date, key: str, manual: bool = False) -> RunResult:
        self._sync_subscribers(now)
        self._backfill_digest()
        manual = manual and not self.dry_run
        if manual:
            # Finish any interrupted edition from today before starting another.
            for ed in self.state["editions"].values():
                if ed.get("edition_date", ed["date"][:10]) == key and ed["status"] in ("ready", "delivering") and ed.get("chunks"):
                    log.info("Resuming delivery of edition %s before a new manual edition", ed["date"])
                    return self._deliver(ed)
            n = 1 + sum(1 for k in self.state["editions"] if k.startswith(f"{key}-m"))
            key = f"{key}-m{n}"
        edition = self.state["editions"].get(key)
        if edition and edition["status"] == "delivered":
            log.info("Edition %s already delivered; nothing to do", key)
            return RunResult(outcome="already_delivered", edition_date=key, stories=len(edition.get("story_event_ids", [])))
        if edition and edition["status"] in ("ready", "delivering") and edition.get("chunks"):
            if self._hold_until is not None and not self.dry_run and now < self._hold_until:
                return RunResult(outcome="prepared", edition_date=key, stories=len(edition.get("story_event_ids", [])))
            if self.dry_run:
                return RunResult(outcome="dry_run", edition_date=key, stories=len(edition.get("story_event_ids", [])))
            log.info("Resuming delivery of edition %s", key)
            return self._deliver(edition)
        if not self.dry_run and not self._recipients():
            # Don't spend model quota on an edition nobody will receive.
            self._error("No subscribers yet: share the bot's invite link and have people press Start")
            return RunResult(outcome="no_subscribers", edition_date=key)

        previous = edition or {}
        edition = {
            "date": key,
            "edition_date": ed_date.isoformat(),
            "manual": manual,
            "status": "building",
            "created_at": iso(now),
            "attempts": int(previous.get("attempts", 0)) + 1,
            "failure_notified": bool(previous.get("failure_notified", False)),
            "dry_run": self.dry_run,
        }
        self.state["editions"][key] = edition

        reports = self._collect(now)
        self.state.setdefault("collection", {})["last_at"] = iso(now)
        self._save()
        self._screen(now)
        self._save()
        self._analyse(now)
        self._save()
        # A thin day is filled up to edition.min_target_stories; a manual
        # (extra) edition carries only what is new and good enough.
        target = 0 if manual else self.s.edition.min_target_stories
        stories = self._select(now, target)
        if len(stories) < target and self._topup_analyses(now, len(stories)):
            self._save()
            stories = self._select(now, target)
        weekly_quiz = self._weekly_quiz_due(ed_date, manual)  # one more quiz and check later in this run
        self._enrich(stories, ed_date, weekly_quiz)
        self._save()
        self._log_selection(stories)
        self._count_close_facts(stories)
        mcqs, mcq_problem = self._questions(stories, ed_date, weekly_quiz)

        unprocessed = self._unprocessed_count(now)
        partial_reasons: list[str] = []
        if self.llm_stop_reason == "quota":
            partial_reasons.append("AI মডেলের ফ্রি কোটা/অনুরোধ-সীমা শেষ হওয়ায় সব খবর বিশ্লেষণ করা যায়নি।")
        elif self.llm_stop_reason:
            partial_reasons.append("AI মডেলে ত্রুটির কারণে বিশ্লেষণ অসম্পূর্ণ।")
        if self.screening_incomplete and not self.llm_stop_reason:
            partial_reasons.append("প্রাথমিক বাছাই (screening) সম্পূর্ণ হয়নি।")
        if mcq_problem:
            partial_reasons.append(mcq_problem)

        collectable = [src for src in self.sources if src.collectable]
        all_sources_failed = bool(collectable) and reports and all(not r.ok for r in reports)
        broken = bool(self.llm_stop_reason or self.screening_incomplete or all_sources_failed or not collectable)
        earlier_today = any(
            e.get("edition_date") == ed_date.isoformat() and e["status"] == "delivered" and e.get("story_event_ids")
            for e in self.state["editions"].values()
        )
        # An edition without a story is never sent and never counts as
        # delivered: the day stays open, and a later run tries again.
        if not stories and manual and not broken:
            log.info("Nothing new for an extra edition; nothing sent")
            edition.update(status="failed", failure_reason="no new stories for an extra edition")
            self._save()
            return RunResult(outcome="nothing_new", edition_date=key)
        if not stories and (broken or partial_reasons or not earlier_today):
            if not collectable:
                reason = "কোনো সংবাদ উৎস চালু (enabled) নেই।"
            elif all_sources_failed:
                reason = "কোনো সংবাদ উৎস থেকে খবর আনা যায়নি।"
            elif self.llm_stop_reason == "quota":
                reason = "AI মডেলের ফ্রি কোটা শেষ, তাই আজ বিশ্লেষণ করা যায়নি।"
            elif broken:
                reason = "AI মডেলে ত্রুটি, তাই আজ বিশ্লেষণ করা যায়নি।"
            else:
                reason = "বিসিএস-এর জন্য যথেষ্ট প্রাসঙ্গিক ও যাচাইযোগ্য কোনো খবর এখনো পাওয়া যায়নি।"
            return self._fail(edition, ed_date, reason, unprocessed)

        if not stories:
            # A manual edition already went out today and nothing new turned up:
            # don't message everyone just to say so.
            edition.update(status="delivered", delivered_at=iso(utcnow()), recipients=0, story_event_ids=[], mcqs=[], chunks=[], skipped="nothing new since an earlier edition today")
            self._save()
            return RunResult(outcome="delivered", edition_date=key)

        # MCQs that fit Telegram's limits go out as quiz polls; others as text.
        quiz_polls, text_mcqs = [], mcqs
        if self.s.telegram.mcq_as_quiz:
            converted = [(q, as_quiz_poll(q, i)) for i, q in enumerate(mcqs, start=1)]
            quiz_polls = [p for _, p in converted if p]
            text_mcqs = [q for q, p in converted if p is None]
        weekly = self._weekly(ed_date, stories, manual, mcqs)
        weekly_sections = []
        if weekly:
            try:
                weekly_sections = render_weekly(
                    [tuple(e) for e in weekly["entries"]], date.fromisoformat(weekly["from"]), ed_date, weekly["mcqs"], gk_lookup(self.state)
                )
            except Exception as exc:  # optional: the edition still goes out, without its weekly revision
                self._error(f"Weekly revision skipped: {type(exc).__name__}: {exc}")
                weekly = None
        sections = render_edition(
            ed_date,
            stories,
            text_mcqs,
            partial_reasons,
            unprocessed if partial_reasons else 0,
            self.sources,
            self.s.edition.mcq_count,
            notices=self._model_notices() + self._source_notices(now),
            extra=manual,
            since_last=earlier_today,
            quiz_count=len(quiz_polls),
            extra_sections=weekly_sections,
        )
        chunks = chunk_sections(sections, self.s.telegram.max_message_chars)
        items = [{"index": i, "kind": "text", "text": c, "sha": sha256(c)[:16]} for i, c in enumerate(chunks)]
        items += [{"index": len(chunks) + i, "kind": "quiz", "poll": p} for i, p in enumerate(quiz_polls)]
        feedback = feedback_poll(stories) if self.s.telegram.feedback_poll else None
        if feedback:
            items.append({"index": len(items), "kind": "poll", "poll": feedback, "event_ids": [st["event_id"] for st in stories[:9]]})
        edition.update(
            status="ready",
            partial=bool(partial_reasons),
            partial_reasons=partial_reasons,
            unprocessed_candidates=unprocessed,
            story_event_ids=[st["event_id"] for st in stories],
            mcqs=mcqs,
            chunks=items,
        )
        if weekly:
            edition["weekly"] = weekly
        self._plan_monthly(edition, ed_date, manual)
        output_path = self._write_output(key, [_preview(it) for it in items], edition)
        if stories:
            self._build_pdf(edition, ed_date, stories, mcqs, partial_reasons, manual)
        self._save()

        if self._hold_until is not None and not self.dry_run:
            effective_now = now + timedelta(seconds=time.monotonic() - self._started)
            if effective_now < self._hold_until:
                log.info("Edition %s prepared; holding until %s for delivery", key, iso(self._hold_until))
                edition["hold_until"] = iso(self._hold_until)
                self._save()
                return RunResult(outcome="prepared", edition_date=key, stories=len(stories), mcqs=len(mcqs), partial=bool(partial_reasons), output_path=output_path)

        if self.dry_run:
            log.info("Dry run: edition rendered to %s, not sent", output_path)
            res = RunResult(outcome="dry_run", edition_date=key, stories=len(stories), mcqs=len(mcqs), partial=bool(partial_reasons), output_path=output_path)
            return res
        res = self._deliver(edition)
        res.output_path = output_path
        res.mcqs = len(mcqs)
        return res

    # ------------------------------------------------------------------ Stage A+B
    def _collect(self, now: datetime) -> list[SourceReport]:
        max_items = self.s.collection.max_items_per_source
        if self.offline_feed_dir is not None:
            items, reports = load_fixture_items(self.sources, self.offline_feed_dir, now, max_items)
        else:
            items, reports = collect(self.sources, self.feed_fetcher, now, max_items, self.s.collection.max_feed_bytes)
        self._update_source_health(reports, now)
        for r in reports:
            if not r.ok:
                self._error(f"Source {r.source_id} failed: {r.error}")

        new_items: list[FeedItem] = []
        for item in items:
            if item.id in self.state["articles"]:
                continue
            if item.date_status == "ok" and not self._fresh(item.published_at, now):
                continue  # old item still in the feed
            if self._excluded(item):
                self.prefiltered += 1
                continue  # off-syllabus section (sports, opinion, district, ...); never costs a model call
            new_items.append(item)
        if self.prefiltered:
            log.info("Pre-filter dropped %d off-syllabus items (sections/titles)", self.prefiltered)
        if not new_items:
            log.info("No new articles")
            return reports

        new_dicts = [i.to_dict() for i in new_items]
        horizon = now - timedelta(hours=self.s.edition.freshness_hours * 2)
        existing = [
            a for a in self.state["articles"].values()
            if a.get("event_id") and (parse_iso(a.get("retrieved_at")) or horizon) >= horizon
        ]
        mapping = assign_events(new_dicts, existing)
        for art in new_dicts:
            eid = mapping[art["id"]]
            art["event_id"] = eid
            art["content_hash"] = sha256(normalize_text(art["title"] + " " + art["excerpt"]))[:16]
            art["extraction"] = None
            self.state["articles"][art["id"]] = art
            ev = self.state["events"].get(eid)
            if ev is None:
                self.state["events"][eid] = {
                    "event_id": eid,
                    "article_ids": [art["id"]],
                    "status": "new",
                    "created_at": iso(now),
                    "updated_at": iso(now),
                    "screening": None,
                    "screening_attempts": 0,
                    "analysis": None,
                    "attempts": 0,
                    "last_error": None,
                    "included_in": None,
                }
            elif art["id"] not in ev["article_ids"]:
                ev["article_ids"].append(art["id"])
                ev["updated_at"] = iso(now)
        log.info("Collected %d new articles into %d events", len(new_dicts), len(set(mapping.values())))
        return reports

    def _excluded(self, item: FeedItem) -> bool:
        path = (urlsplit(item.url).path or "/").lower()
        if not path.endswith("/"):
            path += "/"
        if any(seg in path for seg in self.s.filters.exclude_url_paths):
            return True
        return any(p.search(item.title) for p in self._title_filters)

    def _update_source_health(self, reports: list[SourceReport], now: datetime) -> None:
        health = self.state["source_health"]
        active = {src.id for src in self.sources if src.collectable}
        for sid in [k for k in health if k not in active]:
            del health[sid]  # disabled or removed sources: no stale failure counts
        for r in reports:
            h = health.setdefault(r.source_id, {"consecutive_failures": 0})
            h["last_attempt"] = iso(now)
            if r.ok:
                h.update(last_success=iso(now), consecutive_failures=0, last_item_count=r.item_count, last_warnings=r.warnings[:5])
                h.pop("failing_since", None)
            else:
                if not h.get("consecutive_failures"):
                    h["failing_since"] = iso(now)
                else:
                    since, worked = parse_iso(h.get("failing_since")), parse_iso(h.get("last_success"))
                    if since is None or (worked is not None and worked > since):
                        # Missing (failing since before this field existed) or
                        # stale (left by older code): the last success bounds it.
                        h["failing_since"] = h.get("last_success")
                h.update(last_failure=iso(now), last_error=self.s.secrets.redact(str(r.error))[:300])
                h["consecutive_failures"] = int(h.get("consecutive_failures", 0)) + 1

    def _source_notices(self, now: datetime) -> list[str]:
        """Feeds that have failed for about a day (see SOURCE_FAILURE_ALERT)."""
        notices = []
        for src in self.sources:
            h = self.state["source_health"].get(src.id, {})
            if not src.collectable or h.get("consecutive_failures", 0) < SOURCE_FAILURE_ALERT:
                continue
            since = parse_iso(h.get("failing_since"))
            if since is None or now - since >= timedelta(hours=SOURCE_FAILURE_ALERT_HOURS):
                notices.append(f"উৎস সমস্যা: {src.name} থেকে এক দিনের বেশি সময় ধরে খবর আনা যাচ্ছে না।")
        return notices

    # ------------------------------------------------------------------ Stage C
    def _screen(self, now: datetime) -> None:
        events = [
            ev for ev in self.state["events"].values()
            if (ev["status"] == "new" or self._legacy_screening(ev)) and self._fresh(self._event_time(ev), now)
        ]
        events.sort(key=lambda ev: (self._event_time(ev) or "", ev["event_id"]), reverse=True)
        events = self._cap_per_source(events)[: self.s.screening.max_candidates]
        if not events:
            return
        payload = []
        for ev in events:
            primary = self._articles_of(ev)[0]
            payload.append(
                {
                    "event_id": ev["event_id"],
                    "title": primary["title"],
                    "excerpt": primary.get("excerpt", ""),
                    "source_name": ", ".join(sorted({a["source_name"] for a in self._articles_of(ev)})),
                    "published_at": primary.get("published_at"),
                }
            )
        recent = [{k: r[k] for k in ("event_id", "date", "headline", "title", "hook")} for r in self._recent_sent(now)]
        outcome = None
        try:
            outcome = screen_events(
                self.llm, payload, self.s.screening.batch_size, self.profile, self.s.selection.maybe_min_priority, recent=recent
            )
        except QuotaExhaustedError as exc:
            self.llm_stop_reason = "quota"
            self._error(f"Screening stopped: {exc}")
            outcome = getattr(exc, "partial", None)
        except PermanentLLMError as exc:
            self.llm_stop_reason = f"permanent: {exc}"
            self._error(f"Screening failed permanently: {exc}")
            outcome = getattr(exc, "partial", None)
        except (InvalidResponseError, TransientLLMError, LLMError) as exc:
            self._error(f"Screening failed: {exc}")
            outcome = getattr(exc, "partial", None)

        decided = outcome.decisions if outcome else {}
        if outcome and outcome.merges:
            self._apply_merges(outcome.merges, decided)
        # Out of quota, or no answer at all: the model's failure, not the
        # articles', so a later run may still try them.
        outage = self.llm_stop_reason == "quota" or not decided
        for ev in events:
            eid = ev["event_id"]
            if eid not in self.state["events"]:
                continue  # merged into another event
            dec = decided.get(eid)
            if dec is None:
                ev["screening_attempts"] = ev.get("screening_attempts", 0) + (0 if outage else 1)
                self.screening_incomplete = True
                if ev["screening_attempts"] >= MAX_SCREENING_ATTEMPTS:
                    ev["status"] = "failed"
                    ev["last_error"] = "Screening failed repeatedly"
                continue
            ev["screening"] = dec
            ev["status"] = {"select": "selected", "maybe": "maybe", "reject": "rejected"}[dec["decision"]]
            reason = dec.get("forced_reject") or dec["decision"]
            self.screen_stats[reason] = self.screen_stats.get(reason, 0) + 1
            ev["updated_at"] = iso(now)

    def _cap_per_source(self, events: list[dict]) -> list[dict]:
        """screening.max_candidates_per_source: of the events that come only
        from a capped feed, keep the newest N (``events`` is newest first). The
        rest stay "new" and cost no model call; an event another feed also
        reported is never capped."""
        caps = self.s.screening.max_candidates_per_source
        if not caps:
            return events
        kept, taken = [], Counter()
        for ev in events:
            feeds = {a["source_id"] for a in self._articles_of(ev)}
            feed = feeds.pop() if len(feeds) == 1 else None
            if feed in caps:
                if taken[feed] >= caps[feed]:
                    continue
                taken[feed] += 1
            kept.append(ev)
        if len(kept) < len(events):
            log.info("Screening: %d candidates over per-source caps left out", len(events) - len(kept))
        return kept

    def _recent_sent(self, now: datetime) -> list[dict]:
        """Stories delivered in the last RECENT_DAYS days, newest first."""
        tz = get_tz(self.s.edition.timezone)
        cutoff = (now.astimezone(tz).date() - timedelta(days=RECENT_DAYS)).isoformat()
        out: list[dict] = []
        editions = sorted(self.state["editions"].values(), key=lambda e: e.get("delivered_at") or "", reverse=True)
        for ed in editions:
            day = ed.get("edition_date") or ed["date"][:10]
            if ed.get("status") != "delivered" or day < cutoff:
                continue
            for eid in ed.get("story_event_ids") or []:
                ev = self.state["events"].get(eid)
                note = (ev or {}).get("analysis") or {}
                if not note.get("headline_bn"):
                    continue
                arts = self._articles_of(ev)
                out.append(
                    {
                        "event_id": eid,
                        "date": day,
                        "headline": note["headline_bn"],
                        "title": arts[0]["title"] if arts else "",
                        "hook": (ev.get("screening") or {}).get("exam_hook") or "",
                        "topic": note.get("syllabus_topic"),
                        "numbers": distinctive_numbers([f["fact"] for f in note.get("key_facts", [])] + [note.get("what_happened", "")]),
                    }
                )
        return out[:MAX_RECENT]

    @staticmethod
    def _legacy_screening(ev: dict) -> bool:
        """Selected/maybe under the pre-syllabus rules: screen again."""
        return ev["status"] in ("selected", "maybe") and "story_type" not in (ev.get("screening") or {})

    def _apply_merges(self, merges: list[tuple[str, str]], decided: dict[str, dict]) -> None:
        events = self.state["events"]
        matcher = self._event_matcher()
        merges = [(a, b) for a, b in merges if self._plausible_merge(a, b, decided, matcher)]
        groups = {
            eid: events[eid]["article_ids"]
            for pair in merges for eid in pair
            if eid in events and (events[eid]["status"] == "new" or self._legacy_screening(events[eid]))
        }
        merged = merge_groups(groups, [(a, b) for a, b in merges if a in groups and b in groups])
        for root, members in merged.items():
            absorbed = [eid for eid in groups if eid != root and set(groups[eid]) <= set(members)]
            if not absorbed:
                continue
            decisions = [decided[e] for e in [root, *absorbed] if e in decided]
            if decisions:
                best = max(decisions, key=lambda d: (DECISION_RANK[d["decision"]], d["priority"]))
                cats = list(dict.fromkeys(c for d in decisions for c in d["categories"]))
                decided[root] = {**best, "categories": cats}
            events[root]["article_ids"] = members
            for eid in absorbed:
                for aid in events[eid]["article_ids"]:
                    if aid in self.state["articles"]:
                        self.state["articles"][aid]["event_id"] = root
                decided.pop(eid, None)
                del events[eid]
            log.info("Model grouped %s into %s", absorbed, root)

    def _plausible_merge(self, a: str, b: str, decided: dict[str, dict], matcher: EventMatcher) -> bool:
        """A model merge is applied only when both screenings chose the same
        syllabus topic, the titles share a rare word, or titles and exam hooks
        pass the same-event test (a Bengali and an English report share no
        title word, but their English hooks do): a court stay and a UK
        toxic-waste report must never become one event."""
        topic = (decided.get(a) or {}).get("topic")
        if topic and topic == (decided.get(b) or {}).get("topic"):
            return True
        events = self.state["events"]
        if a not in events or b not in events:
            return False
        titles = [" ".join(art["title"] for art in self._articles_of(events[e])) for e in (a, b)]
        if matcher.rare_shared(title_signature(titles[0]), title_signature(titles[1])):
            return True
        hooks = [(decided.get(e) or {}).get("exam_hook") or "" for e in (a, b)]
        if matcher.same(event_signature(titles[0], hooks[0]), event_signature(titles[1], hooks[1])):
            return True
        log.info("Ignored the model's merge of %s and %s: different topics and too little in common", a, b)
        return False

    # ------------------------------------------------------------------ Stage D-F
    def _pending_analysis(self, now: datetime, topup: bool = False) -> list[dict]:
        """Events still to analyse, in the order the per-run budget is spent;
        with ``topup``, also those a thin day's top-up can pick (see
        _could_be_picked), less any this run already tried."""
        maxa = self.s.analysis.max_attempts_per_story
        pending = [
            ev for ev in self.state["events"].values()
            if ev["status"] in ("selected", "maybe") and ev.get("attempts", 0) < maxa and self._fresh(self._event_time(ev), now)
            and self._could_be_picked(ev, topup) and not (topup and ev["event_id"] in self._attempted)
        ]
        # Highest expected exam value first; at equal priority "select" before "maybe", then the newest.
        pending.sort(key=lambda ev: (-_priority(ev), ev["status"] != "selected", -_timestamp(self._event_time(ev)), ev["event_id"]))
        if not pending:
            return pending
        matcher = self._event_matcher()
        normal = self.s.selection.min_priority_normal
        done = [
            (ev["event_id"], _screen_topic(ev), self._event_signature(ev), self._title_words(ev), sent, _priority(ev))
            for ev, sent in self._recently_done(now)
        ]
        queue = []
        for ev in pending:
            topic, sig, words = _screen_topic(ev), self._event_signature(ev), self._title_words(ev)
            # An analysis that was not sent stands in for this report only if
            # it can take the same kind of slot: one analysed at a lower
            # priority (a thin day's top-up, a reserved subject's slot) can't
            # take a normal one.
            bar = min(_priority(ev), normal)
            if topic and not _accepted_followup(ev.get("screening") or {}) and any(
                eid != ev["event_id"] and topic == t and (sent or prio >= bar) and matcher.same_by_titles(sig, other, words, other_words)
                for eid, t, other, other_words, sent, prio in done
            ):
                continue  # a second report of an event analysed or sent lately
            queue.append(ev)
        return self._reserve_analysis_calls(queue)

    def _could_be_picked(self, ev: dict, topup: bool = False) -> bool:
        """Ranking gives a normal slot only from selection.min_priority_normal;
        below it a story can only take a reserved subject's slot, so it gets an
        analysis call only when its screening topic can fill one, or (``topup``)
        on a thin day from selection.topup_min_priority."""
        sel = self.s.selection
        if _priority(ev) >= (sel.topup_min_priority if topup else sel.min_priority_normal):
            return True
        topic = self.profile.topics.get(_screen_topic(ev))
        return topic is not None and can_fill_reserve(topic.id, topic.subject, sel.reserve_subjects)

    def _recently_done(self, now: datetime) -> list[tuple[dict, bool]]:
        """Events analysed, or sent, in the last ANALYSED_RECENTLY_HOURS
        hours, each with whether it was sent."""
        since = now - timedelta(hours=ANALYSED_RECENTLY_HOURS)
        sent = {
            eid for ed in self.state["editions"].values()
            if ed.get("status") == "delivered" and _timestamp(ed.get("delivered_at")) >= since.timestamp()
            for eid in ed.get("story_event_ids") or []
        }
        return [
            (ev, ev["event_id"] in sent) for ev in self.state["events"].values()
            if ev["event_id"] in sent or (ev.get("analysis") and _timestamp(ev.get("analysed_at")) >= since.timestamp())
        ]

    def _reserve_analysis_calls(self, queue: list[dict]) -> list[dict]:
        """Bring the best item of each RESERVED_ANALYSIS_TOPICS family (with
        enough priority) inside the analysis budget when the budget would miss
        it; the weakest other item in the budget makes way."""
        budget = self.s.analysis.max_analyses_per_run
        head, rest = queue[:budget], queue[budget:]
        present = {f: next((ev for ev in head if _screen_topic(ev).startswith(f)), None) for f in RESERVED_ANALYSIS_TOPICS}
        keep = {ev["event_id"] for ev in present.values() if ev}  # a family's own item never makes way
        for family in RESERVED_ANALYSIS_TOPICS:
            if present[family]:
                continue
            best = next(
                (ev for ev in rest if _screen_topic(ev).startswith(family) and _priority(ev) >= RESERVED_ANALYSIS_MIN_PRIORITY), None
            )
            movable = [ev for ev in head if ev["event_id"] not in keep]
            if best is None or not movable:
                continue
            head.remove(movable[-1])
            rest.insert(0, movable[-1])
            rest.remove(best)
            head.append(best)
            keep.add(best["event_id"])
        return head + rest

    def _unprocessed_count(self, now: datetime) -> int:
        return sum(1 for ev in self._pending_analysis(now) if ev["status"] == "selected")

    def _analysis_input(self, ev: dict) -> AnalysisInput | None:
        excerpt_fallback: AnalysisInput | None = None
        for art in self._articles_of(ev):
            src = self.sources_by_id.get(art["source_id"])
            if src and src.fetch_articles:
                extraction = self.fetch_article(art["url"])
            else:
                extraction = Extraction(status="failed", reason="Article fetching disabled for source")
            art["extraction"] = {"status": extraction.status, "reason": extraction.reason[:200], "chars": len(extraction.text)}
            if extraction.status == "ok":
                art["content_hash"] = sha256(normalize_text(extraction.text))[:16]
            choice = choose_analysis_input(extraction, art.get("excerpt", ""), self.s.extraction.min_excerpt_chars_for_analysis)
            if choice is None:
                continue
            mode, text = choice
            if mode == FULL:
                return AnalysisInput(mode=mode, text=text, article_id=art["id"])
            if excerpt_fallback is None:
                excerpt_fallback = AnalysisInput(mode=mode, text=text, article_id=art["id"])
        return excerpt_fallback

    def _analyse(self, now: datetime, limit: int | None = None, topup: bool = False) -> None:
        if self.llm_stop_reason:
            return
        budget = self.s.analysis.max_analyses_per_run - self.analyses_done
        if limit is not None:
            budget = min(budget, limit)
        for ev in self._pending_analysis(now, topup)[: max(budget, 0)]:
            if self.llm.quota_exhausted:
                self.llm_stop_reason = self.llm_stop_reason or "quota"
                break
            self._attempted.add(ev["event_id"])
            inp = self._analysis_input(ev)
            if inp is None:
                ev["status"] = "failed"
                ev["last_error"] = "No accessible article text or sufficient excerpt"
                self._save()
                continue
            art = self.state["articles"][inp.article_id]
            ev["attempts"] = ev.get("attempts", 0) + 1
            self.analyses_done += 1
            screening = ev.get("screening") or {}
            followup = None
            if isinstance(screening.get("followup_of"), dict):
                # The earlier story's facts, so the follow-up adds to them instead of repeating them.
                earlier = (self.state["events"].get(screening["followup_of"].get("event_id")) or {}).get("analysis") or {}
                followup = {
                    **screening["followup_of"],
                    "new_development": screening.get("new_development", ""),
                    "facts": [f["fact"] for f in earlier.get("key_facts", []) if isinstance(f, dict) and f.get("fact")],
                }
            try:
                note = analyse(
                    self.llm, inp, art["title"], art["source_name"], art.get("published_at"), self.s.weights,
                    self.profile, self.s.selection.min_syllabus_relevance, followup=followup,
                )
                if note.get("syllabus_topic"):
                    note["syllabus_label"] = self.profile.topics[note["syllabus_topic"]].label
            except AnalysisRejected as exc:
                ev["status"] = "analysis_rejected"
                ev["last_error"] = str(exc)[:300]
            except QuotaExhaustedError as exc:
                ev["attempts"] -= 1  # not the story's fault
                self.llm_stop_reason = "quota"
                self._error(f"Analysis stopped: {exc}")
                break
            except PermanentLLMError as exc:
                ev["attempts"] -= 1
                self.llm_stop_reason = f"permanent: {exc}"
                self._error(f"Analysis stopped: {exc}")
                break
            except Exception as exc:  # invalid output, exhausted retries, or a reply our checks didn't expect
                ev["last_error"] = self.s.secrets.redact(f"{type(exc).__name__}: {exc}")[:300]
                if ev["attempts"] >= self.s.analysis.max_attempts_per_story:
                    ev["status"] = "failed"
                self._error(f"Analysis of {ev['event_id']} failed: {type(exc).__name__}: {exc}")
            else:
                ev["analysis"] = note
                ev["status"] = "analysed"
                ev["last_error"] = None
                ev["analysed_at"] = iso(now)
            ev["updated_at"] = iso(now)
            self._save()  # checkpoint after every story

    def _topup_analyses(self, now: datetime, have: int) -> int:
        """Thin day: analyse screened stories of selection.topup_min_priority
        that the normal queue skips, TOPUP_CALLS_PER_STORY per missing story
        (at most analysis.topup_max_analyses, within the run's budget). The
        ranking's top-up can then pick them. Returns the calls made."""
        if self.llm_stop_reason or self.llm.quota_exhausted:
            return 0
        missing = self.s.edition.min_target_stories - have
        limit = min(self.s.analysis.topup_max_analyses, TOPUP_CALLS_PER_STORY * missing)
        before = self.analyses_done
        if limit > 0:
            self._analyse(now, limit=limit, topup=True)
        made = self.analyses_done - before
        log.info("Thin day: %d stories passed; %d more analysed (screening priority >= %s)", have, made, self.s.selection.topup_min_priority)
        return made

    # ------------------------------------------------------------------ Stage E
    def _log_selection(self, stories: list[dict]) -> None:
        """Human-readable selection report in the run log (for tuning)."""
        log.info("Selection report: pre-filtered %d items; screening %s", self.prefiltered, dict(sorted(self.screen_stats.items())))
        rejected = [ev for ev in self.state["events"].values() if ev["status"] == "analysis_rejected" and ev.get("last_error")]
        for ev in rejected[-10:]:
            title = self._articles_of(ev)[0]["title"] if self._articles_of(ev) else ev["event_id"]
            log.info("  analysis rejected: %s :: %s", title[:80], ev["last_error"][:120])
        for st in stories:
            a = st["analysis"]
            log.info("  SELECTED%s [%s] %s :: %s", " (thin-day top-up)" if st.get("topup") else "", a["score"], a.get("syllabus_topic"), a["headline_bn"][:90])

    def _count_close_facts(self, stories: list[dict]) -> None:
        """How many facts from Bengali papers are nearly the paper's own
        sentence, although the prompt asks for the note's own: a number to
        watch, never a reason to leave a fact out."""
        try:
            notes = [st["analysis"] for st in stories
                     if (self.state["articles"].get(st["analysis"].get("analysed_article_id")) or {}).get("language") == "bn"]
            self.bengali_facts = sum(len(note["key_facts"]) for note in notes)
            self.close_facts = sum(len(close_facts(note)) for note in notes)
            log.info("%d of %d facts from Bengali papers are close to the paper's wording", self.close_facts, self.bengali_facts)
        except Exception as exc:  # no count is worth an edition
            log.warning("Facts close to the paper's wording not counted: %s: %s", type(exc).__name__, exc)

    def _story_for_event(self, ev: dict) -> dict:
        arts = self._articles_of(ev)
        analysed = self.state["articles"].get(ev["analysis"].get("analysed_article_id")) or arts[0]
        links, names = [], []
        for a in [analysed, *[x for x in arts if x is not analysed]]:
            if a["source_name"] not in names and len(links) < MAX_LINKS_PER_STORY:
                names.append(a["source_name"])
                links.append((a["source_name"], a["url"]))
        screening = ev.get("screening") or {}
        return {
            "event_id": ev["event_id"],
            "analysis": ev["analysis"],
            "score": ev["analysis"]["score"],
            "published_at": analysed.get("published_at"),
            "date_status": analysed.get("date_status"),
            "source_names": names,
            "links": links,
            "primary_url": analysed["url"],
            "primary_source": analysed["source_name"],
            # For ranking: the same-event test and the priority gates.
            "title": arts[0]["title"],
            "hook": screening.get("exam_hook") or "",
            "priority": float(screening.get("priority") or 0),
            # The weekly revision groups a follow-up with the story it follows.
            "followup_of": screening.get("followup_of"),
        }

    def _event_signature(self, ev: dict) -> set[str]:
        arts = self._articles_of(ev)
        return event_signature(arts[0]["title"] if arts else "", (ev.get("screening") or {}).get("exam_hook") or "")

    def _title_words(self, ev: dict) -> set[str]:
        arts = self._articles_of(ev)
        return title_signature(arts[0]["title"]) if arts else set()

    def _event_matcher(self) -> EventMatcher:
        """Same-event test, with word rarity measured over every event kept in
        state (about two weeks of news)."""
        return EventMatcher(self._event_signature(ev) for ev in self.state["events"].values())

    def _last_delivered(self) -> dict | None:
        done = [ed for ed in self.state["editions"].values() if ed.get("status") == "delivered" and ed.get("delivered_at")]
        return max(done, key=lambda ed: _timestamp(ed["delivered_at"]), default=None)

    @staticmethod
    def _lost_before(ev: dict, last: dict | None) -> bool:
        """Analysed in time for the last delivered edition (by the run that
        built it, or earlier) but not sent in it: it competed and lost. Compared
        with the edition's build time, which comes from the same run clock as
        analysed_at; only the building run analyses between build and send."""
        analysed = parse_iso(ev.get("analysed_at"))
        if not last or analysed is None:
            return False
        built = parse_iso(last.get("created_at"))
        if built is not None:
            return analysed <= built
        sent = parse_iso(last.get("delivered_at"))
        return sent is not None and analysed < sent

    def _week_topic_counts(self, now: datetime) -> Counter:
        """Stories per syllabus topic in the editions delivered over the last
        TOPIC_WEEK_DAYS days, today's included (all of them: no MAX_RECENT cut)."""
        first = (now.astimezone(get_tz(self.s.edition.timezone)).date() - timedelta(days=TOPIC_WEEK_DAYS - 1)).isoformat()
        counts: Counter = Counter()
        for ed in self.state["editions"].values():
            if ed.get("status") != "delivered" or (ed.get("edition_date") or ed["date"][:10]) < first:
                continue
            for eid in ed.get("story_event_ids") or []:
                topic = ((self.state["events"].get(eid) or {}).get("analysis") or {}).get("syllabus_topic")
                if topic:
                    counts[topic] += 1
        return counts

    def _select(self, now: datetime, min_count: int | None = None) -> list[dict]:
        """The edition's stories. ``min_count`` (default
        edition.min_target_stories) is the floor the ranking's thin-day top-up
        fills to; 0 turns the top-up off."""
        recent = self._recent_sent(now)
        last = self._last_delivered()
        matcher = self._event_matcher()
        last_ids = (last or {}).get("story_event_ids") or []
        last_sent = [self._event_signature(self.state["events"][eid]) for eid in last_ids if eid in self.state["events"]]
        stories = []
        for ev in self.state["events"].values():
            if not (
                ev["status"] == "analysed" and ev.get("analysis") and self._articles_of(ev) and self._fresh(self._event_time(ev), now)
                and ev["analysis"].get("syllabus_topic")  # analyses made before the syllabus calibration are ignored
            ):
                continue
            earlier = self._repeat_of_sent(ev, recent)
            if earlier:
                ev["status"] = "analysis_rejected"
                ev["last_error"] = f"Repeat of a story already sent on {earlier['date']}: {earlier['headline'][:80]}"
                log.info("Skipping repeat: %s (sent %s)", ev["analysis"]["headline_bn"][:80], earlier["date"])
                continue
            story = self._story_for_event(ev)
            if self._lost_before(ev, last):
                # It lost in the last edition. A second report of an event sent
                # there stays out (the ranking held it out as one, whatever its
                # topic); anything else brings day-old news, so it must clearly win.
                if any(matcher.same(self._event_signature(ev), sig) for sig in last_sent):
                    log.info("Skipping %s: same event as a story sent in %s", ev["analysis"]["headline_bn"][:80], last["date"])
                    continue
                story["score"] = round(story["score"] - LOST_BEFORE_PENALTY, 1)
            stories.append(story)
        sel = self.s.selection
        words = {st["event_id"]: event_signature(st["title"], st["hook"]) for st in stories}
        # On one topic (where the thin-day top-up can take a second story) the
        # Bengali notes are compared too: the preview of 2026-12-22 took both
        # Prothom Alo's and the Daily Star's report of Bangladesh Bank's KYC
        # order, whose titles share no rare word.
        notes = {st["event_id"]: note_signature(st["analysis"]) for st in stories}
        note_matcher = EventMatcher(note_signature(ev["analysis"]) for ev in self.state["events"].values() if ev.get("analysis"))

        def same_event(a: dict, b: dict) -> bool:
            if matcher.same(words[a["event_id"]], words[b["event_id"]]):
                return True
            topic = a["analysis"].get("syllabus_topic")
            return bool(topic) and topic == b["analysis"].get("syllabus_topic") and note_matcher.same(notes[a["event_id"]], notes[b["event_id"]])

        return rank_stories(
            stories, self.s.edition.min_story_score, self.s.edition.max_stories, sel.max_stories_per_topic,
            sel.max_stories_per_subject, sel.reserve_subjects,
            min_priority_normal=sel.min_priority_normal,
            same_event=same_event,
            week_counts=self._week_topic_counts(now),
            max_per_topic_week=sel.max_stories_per_topic_week,
            min_count=self.s.edition.min_target_stories if min_count is None else min_count,
            topup_min_priority=sel.topup_min_priority,
        )

    @staticmethod
    def _repeat_of_sent(ev: dict, recent: list[dict]) -> dict | None:
        """Safety net behind the screening model: a story already sent with
        the same syllabus topic and distinctive figures, or with nearly the
        same headline on any topic. A follow-up is exempt only when screening
        named a real development (NEW_DEVELOPMENTS); screenings made before
        development_kind existed keep the old blanket exemption."""
        if _accepted_followup(ev.get("screening") or {}):
            return None
        note = ev["analysis"]
        numbers = distinctive_numbers([f["fact"] for f in note.get("key_facts", [])] + [note.get("what_happened", "")])
        headline = title_signature(note["headline_bn"])
        for r in recent:
            if r["event_id"] == ev["event_id"]:
                continue
            if r["topic"] == note.get("syllabus_topic") and same_story(numbers, note["headline_bn"], r["numbers"], r["headline"]):
                return r
            if jaccard(headline, title_signature(r["headline"])) >= HEADLINE_REPEAT:
                return r
        return None

    # ------------------------------------------------------------------ Stage F2
    def _check_provider(self) -> str:
        """The provider for check calls (llm.check_provider) when its key is
        configured, else "" (normal order)."""
        name = self.s.llm.check_provider
        return name if name and name in getattr(self.llm, "provider_names", []) else ""

    def _weekly_quiz_due(self, ed_date: date, manual: bool) -> bool:
        """Whether this run also writes the weekly quiz (see _weekly)."""
        rv = self.s.revision
        return not manual and rv.weekly_mcqs > 0 and is_weekly_day(ed_date, rv.weekly_day)

    def _enrich(self, stories: list[dict], ed_date: date, weekly_quiz: bool = False) -> None:
        """Related static GK for the stories being sent (optional extra:
        propose, blind check, audit). GK stored with a story from an earlier
        run is re-checked under today's rules first. Never blocks or delays
        the edition."""
        for st in stories:
            stored = st["analysis"].get("static_gk")
            if stored:
                st["analysis"]["static_gk"] = [
                    g for g in stored
                    if isinstance(g, dict) and not gk_problem(g.get("statement"), ed_date, g.get("question") or "", g.get("answer_en") or "")
                ]
        todo = [st for st in stories if "static_gk" not in st["analysis"]]
        if not todo or self.llm_stop_reason or self.llm.quota_exhausted:
            return
        # Optional, so it leaves room for what follows: the proposal and the
        # quiz (and the weekly quiz on its day) on the main model; the GK check
        # and audit and each quiz's answer-key check on the check model (or the
        # main one when they run there).
        later = int(weekly_quiz)
        if not calls_fit(self.llm, own=2 + later, checks=3 + later, prefer=self._check_provider()):
            log.info("Static GK skipped: model call budget nearly used")
            return
        sent = sent_gk(self.state, ed_date - timedelta(days=GK_MEMORY_DAYS), ed_date)
        try:
            outcome = enrich_static_gk(
                self.llm, todo, today=ed_date, recent=[(a_en, q) for _st, q, _a, a_en in sent if q and a_en],
                avoid=list(dict.fromkeys(g[0] for g in sent)), prefer=self._check_provider(), reserve=later,
            )
        except Exception as exc:  # an optional section must never cost the edition
            self._error(f"Static GK skipped: {type(exc).__name__}: {exc}")
            return
        log.info("Static GK: proposed by %s, checked by %s, audited by %s",
                 outcome.proposed_by or "-", outcome.checked_by or "-", outcome.audited_by or "-")
        if outcome.checked_by and outcome.checked_by == outcome.proposed_by and len(getattr(self.llm, "provider_names", [])) > 1:
            log.warning("Static GK check ran on the proposer's model (%s)", outcome.checked_by)
        for st in todo:
            st["analysis"]["static_gk"] = outcome.items.get(st["event_id"], [])

    # ------------------------------------------------------------------ Stage G
    def _questions(self, stories: list[dict], ed_date: date, weekly_quiz: bool = False) -> tuple[list[dict], str | None]:
        count = self.s.edition.mcq_count
        if not stories or count <= 0:
            return [], None
        if self.llm_stop_reason or self.llm.quota_exhausted:
            return [], "AI কোটা/ত্রুটির কারণে MCQ তৈরি করা যায়নি।"
        try:
            # Facts quizzed in the last 30 days are not asked again.
            # On the weekly quiz's day the answer-key check is skipped rather
            # than take the main-model call that quiz needs.
            outcome = generate_mcqs(self.llm, stories, count, history=recent_mcqs(self.state, ed_date),
                                    prefer=self._check_provider(), reserve=int(weekly_quiz))
        except QuotaExhaustedError as exc:
            self.llm_stop_reason = "quota"
            self._error(f"MCQ generation stopped: {exc}")
            return [], "AI কোটা শেষ হওয়ায় MCQ তৈরি করা যায়নি।"
        except Exception as exc:  # LLMError, or a reply our checks didn't expect
            self._error(f"MCQ generation failed: {type(exc).__name__}: {exc}")
            return [], "MCQ তৈরিতে ত্রুটি হয়েছে।"
        log.info("MCQs: %d chosen; answer key checked by %s", len(outcome.questions), outcome.checked_by or "the rules only")
        if outcome.check_rejected_all:
            self._error(f"MCQ answer-key check ({outcome.checked_by or '?'}) rejected every shortlisted question")
        return outcome.questions, None

    # ------------------------------------------------------------------ delivery
    def _write_output(self, key: str, chunks: list[str], edition: dict) -> Path | None:
        try:
            out_dir = self.s.output_dir
            out_dir.mkdir(parents=True, exist_ok=True)
            path = out_dir / f"edition-{key}{'-dry-run' if self.dry_run else ''}.txt"
            body = "\n\n".join(f"===== message {i + 1}/{len(chunks)} =====\n{c}" for i, c in enumerate(chunks))
            path.write_text(body + "\n", encoding="utf-8")
            meta = {k: v for k, v in edition.items() if k != "chunks"}
            (out_dir / f"edition-{key}{'-dry-run' if self.dry_run else ''}.json").write_text(
                json.dumps(meta, ensure_ascii=False, indent=1), encoding="utf-8"
            )
            return path
        except OSError as exc:
            self._error(f"Could not write edition output: {exc}")
            return None

    def _pdf_path(self, key: str) -> Path:
        return self.s.output_dir / f"edition-{key}{'-dry-run' if self.dry_run else ''}.pdf"

    def _build_pdf(self, edition: dict, ed_date: date, stories: list[dict], mcqs: list[dict], partial_reasons: list[str], extra: bool) -> bytes | None:
        """Render the edition as a PDF. Best effort: never blocks the text edition."""
        key = edition["date"]
        if self.pdf_builder is None:
            return None
        try:
            html = render_pdf_html(ed_date, stories, mcqs, partial_reasons, self.sources, extra=extra, weekly=edition.get("weekly"),
                                   gk_lookup=gk_lookup(self.state))
            pdf = self.pdf_builder(html)
            if not pdf.startswith(b"%PDF"):
                raise ValueError("builder did not return a PDF")
            path = self._pdf_path(key)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(pdf)
        except Exception as exc:  # PDF problems must never stop delivery
            edition["pdf_error"] = self.s.secrets.redact(f"{type(exc).__name__}: {exc}")[:300]
            self._error(f"PDF could not be created; sending text only: {exc}")
            self._pdf_cache[key] = None
            return None
        edition["pdf"] = {"file": path.name, "bytes": len(pdf), "sha": hashlib.sha256(pdf).hexdigest()[:16]}
        edition.pop("pdf_error", None)
        self._pdf_cache[key] = pdf
        return pdf

    def _pdf_for(self, edition: dict) -> bytes | None:
        """PDF for delivery: from this run, from disk, or rebuilt from state
        (a resumed delivery may run on a fresh machine without the file)."""
        key = edition["date"]
        if key in self._pdf_cache:
            return self._pdf_cache[key]
        if not edition.get("pdf") or not edition.get("story_event_ids"):
            return None
        path = self._pdf_path(key)
        if path.exists():
            self._pdf_cache[key] = path.read_bytes()
            return self._pdf_cache[key]
        events = [self.state["events"].get(eid) for eid in edition["story_event_ids"]]
        if not all(ev and ev.get("analysis") and self._articles_of(ev) for ev in events):
            self._pdf_cache[key] = None
            return None
        stories = [self._story_for_event(ev) for ev in events]
        ed_date = date.fromisoformat(edition.get("edition_date", key[:10]))
        return self._build_pdf(edition, ed_date, stories, edition.get("mcqs", []), edition.get("partial_reasons", []), bool(edition.get("manual")))

    def _broadcast(self, batch: list, send: Callable, on_result: Callable) -> None:
        """Call ``send(item)`` for every item: one by one for a few
        recipients, otherwise in parallel (``telegram.send_workers``) under an
        overall rate limit. ``on_result(item, result_or_TelegramError)`` runs
        in this thread, in completion order; state is checkpointed every
        CHECKPOINT_EVERY messages."""
        t = self.s.telegram
        done = 0

        def handle(item, outcome) -> None:
            nonlocal done
            on_result(item, outcome)
            done += 1
            if done % CHECKPOINT_EVERY == 0:
                self._save()

        if len(batch) <= PARALLEL_FROM or t.send_workers <= 1:
            for item in batch:
                try:
                    outcome = send(item)
                except TelegramError as exc:
                    outcome = exc
                handle(item, outcome)
            return
        gap = 1.0 / t.max_messages_per_second
        lock = threading.Lock()
        next_slot = [time.monotonic()]

        def paced(item):
            with lock:  # reserve the next free slot
                slot = max(next_slot[0], time.monotonic())
                next_slot[0] = slot + gap
            delay = slot - time.monotonic()
            if delay > 0:
                time.sleep(delay)
            try:
                return send(item)
            except TelegramError as exc:
                return exc

        with ThreadPoolExecutor(max_workers=t.send_workers) as pool:
            futures = {pool.submit(paced, item): item for item in batch}
            for future in as_completed(futures):
                handle(futures[future], future.result())

    def _pdf_filename(self, edition: dict) -> str:
        ed_date = date.fromisoformat(edition.get("edition_date", edition["date"][:10]))
        suffix = f"-extra{edition['date'].rsplit('-m', 1)[-1]}" if edition.get("manual") else ""
        return f"Prattohik-{ed_date.isoformat()}{suffix}.pdf"

    # ------------------------------------------------------------------ revision
    def _sent(self, first: date, last: date) -> list[tuple[str, dict]]:
        """The stories sent from ``first`` to ``last``, as corrected since."""
        return entries_between(self.state, first, last, lambda key: corrected_file(self.app_feed, key) if self.app_feed else None)

    def _weekly(self, ed_date: date, stories: list[dict], manual: bool, daily: list[dict] | tuple = ()) -> dict | None:
        """The weekly revision for this edition (on revision.weekly_day);
        ``daily`` is this edition's own quiz, which it never repeats. Optional:
        on any error the edition goes out without it."""
        rv = self.s.revision
        if manual or not is_weekly_day(ed_date, rv.weekly_day):
            return None
        try:
            first = ed_date - timedelta(days=6)
            entries = self._sent(first, ed_date - timedelta(days=1))
            entries += [(ed_date.isoformat(), digest_story(st)) for st in stories]
            if not entries:
                return None
            top = top_entries(entries, rv.weekly_stories, today=ed_date, lookup=gk_lookup(self.state), links=digest_links(self.state))
        except Exception as exc:  # optional: the edition still goes out, without its weekly revision
            self._error(f"Weekly revision skipped: {type(exc).__name__}: {exc}")
            return None
        mcqs: list[dict] = []
        if rv.weekly_mcqs > 0 and not self.llm_stop_reason and not self.llm.quota_exhausted and calls_fit(self.llm, own=1):
            try:
                # Today's daily quiz is not in the history yet (it is recorded on
                # delivery) and is always left out; facts quizzed earlier this week
                # are skipped too, unless that leaves too few.
                asked_today = [{"date": ed_date.isoformat(), **q["key"]} for q in daily if isinstance(q.get("key"), dict)]
                pool = [f for f in weekly_fact_pool(top, today=ed_date, lookup=gk_lookup(self.state)) if not asked_before(f, asked_today)]
                week = recent_mcqs(self.state, ed_date, since=first)
                fresh = [f for f in pool if not asked_before(f, week)]
                if len(fresh) >= 2 * rv.weekly_mcqs:
                    pool = fresh
                outcome = generate_mcqs_from_pool(
                    self.llm, pool, rv.weekly_mcqs, max_gk=rv.weekly_mcqs // 2, max_figures=1, prefer=self._check_provider()
                )
                mcqs = outcome.questions
                if outcome.check_rejected_all:
                    self._error(f"Weekly MCQ answer-key check ({outcome.checked_by or '?'}) rejected every shortlisted question")
            except Exception as exc:  # optional: the revision still goes out without its quiz
                self._error(f"Weekly MCQs skipped: {type(exc).__name__}: {exc}")
        return {"from": first.isoformat(), "to": ed_date.isoformat(), "entries": [list(e) for e in top], "mcqs": mcqs}

    def _plan_monthly(self, edition: dict, ed_date: date, manual: bool) -> None:
        """On the 1st, the scheduled edition also carries last month's PDF."""
        if manual or ed_date.day != 1 or not self.s.revision.monthly_pdf or self.pdf_builder is None:
            return
        month, first, last = previous_month(ed_date)
        entries = self._sent(first, last)
        if entries:
            edition["monthly_pdf"] = {"month": month, "stories": len(entries)}

    def _monthly_pdf_for(self, edition: dict) -> bytes | None:
        info = edition.get("monthly_pdf")
        if not info or self.pdf_builder is None:
            return None
        cache_key = f"monthly-{info['month']}"
        if cache_key in self._pdf_cache:
            return self._pdf_cache[cache_key]
        path = self.s.output_dir / f"BCS-Monthly-{info['month']}.pdf"
        pdf = None
        try:
            if path.exists():
                pdf = path.read_bytes()
            else:
                year, mon = (int(x) for x in info["month"].split("-"))
                first = date(year, mon, 1)
                last = (first.replace(day=28) + timedelta(days=4)).replace(day=1) - timedelta(days=1)
                pdf = self.pdf_builder(render_monthly_pdf_html(info["month"], self._sent(first, last), PDF_CSS))
                if not pdf.startswith(b"%PDF"):
                    raise ValueError("builder did not return a PDF")
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(pdf)
        except Exception as exc:  # never blocks the daily edition
            self._error(f"Monthly PDF could not be created: {type(exc).__name__}: {exc}")
            pdf = None
        self._pdf_cache[cache_key] = pdf
        return pdf

    def _record_digest(self, edition: dict) -> None:
        events = [self.state["events"].get(eid) for eid in edition.get("story_event_ids", [])]
        stories = [self._story_for_event(ev) for ev in events if ev and ev.get("analysis") and self._articles_of(ev)]
        record_digest(self.state, edition, stories, self.s.revision.keep_days)

    def _backfill_digest(self) -> None:
        """Editions delivered before digests existed (while their events are
        kept); also forget poll ids of editions no longer in state."""
        digests = self.state.setdefault("digest", {})
        for key, ed in self.state["editions"].items():
            if ed.get("status") == "delivered" and ed.get("story_event_ids") and key not in digests:
                self._record_digest(ed)
        polls = self.state.setdefault("polls", {})
        for pid in [p for p, v in polls.items() if v.get("e") not in self.state["editions"]]:
            del polls[pid]

    # ------------------------------------------------------------------ owner
    def _owner_report(self, ed_date: date) -> None:
        """Once a week (revision.weekly_day), a health report to the owner only."""
        owner = self.s.telegram.owner_chat_id
        if not owner or self.telegram is None or self.dry_run or not is_weekly_day(ed_date, self.s.revision.weekly_day):
            return
        sent = self.state.setdefault("owner_reports", {})
        if ed_date.isoformat() in sent:
            return
        try:
            self.telegram.send_message(owner, health_report(self.state, ed_date, self.s))
        except TelegramError as exc:
            self._error(f"Owner report not sent: {exc}")
            return
        sent[ed_date.isoformat()] = iso(utcnow())
        for day in [d for d in sent if d < (ed_date - timedelta(days=60)).isoformat()]:
            del sent[day]
        self._save()

    def _recipients(self) -> list[dict]:
        """The public channel (if configured) and, unless turned off, every
        active subscriber's private chat."""
        t = self.s.telegram
        out = [{"chat_id": t.channel_id, "name": "channel", "type": "channel"}] if t.channel_id else []
        if t.dm_subscribers:
            out.extend(active_subscribers(self.state))
        return out

    def _documents(self, edition: dict) -> list[tuple[str, bytes, str, str]]:
        """(record key, bytes, filename, caption) of the files sent after the
        messages: the edition PDF, and on the 1st the previous month's PDF."""
        docs = []
        day = date.fromisoformat(edition.get("edition_date", edition["date"][:10]))
        pdf = self._pdf_for(edition)
        if pdf:
            docs.append(("pdf", pdf, self._pdf_filename(edition), f"📄 {NAME} (PDF) — {bn_date(day)}"))
        monthly = self._monthly_pdf_for(edition)
        if monthly:
            month = edition["monthly_pdf"]["month"]
            docs.append(("monthly", monthly, f"Prattohik-Monthly-{month}.pdf", f"🗓 মাসিক কারেন্ট অ্যাফেয়ার্স সংকলন — {bn_month(month)}"))
        return docs

    def _send_item(self, chat_id: str, item: dict):
        kind = item.get("kind", "text")
        if kind in ("quiz", "poll"):
            return self.telegram.send_poll(chat_id, item["poll"])
        return self.telegram.send_message(chat_id, item["text"])

    def _track_poll(self, edition: dict, item: dict, poll_id: str | None) -> None:
        if poll_id:
            self.state.setdefault("polls", {})[poll_id] = {"e": edition["date"], "i": item["index"], "k": item.get("kind"), "c": [], "n": 0}

    def _deliver(self, edition: dict) -> RunResult:
        """Send the stored items (messages, quiz and feedback polls), then the
        PDF(s), to the channel and every active subscriber.

        Round by round (item 1 to everyone, then item 2, ...), so each
        recipient still gets the parts in order while sends to different
        people overlap. Progress is checkpointed in batches, so an interrupted
        run resumes where it stopped and resends at most the last few
        messages. One recipient's failure never blocks the others; a
        recipient whose send failed gets nothing more this run (no gaps).
        """
        key = edition["date"]
        result = RunResult(
            outcome="failed",
            edition_date=key,
            stories=len(edition.get("story_event_ids", [])),
            mcqs=len(edition.get("mcqs", [])),
            partial=bool(edition.get("partial")),
        )
        if self.telegram is None:
            self._error("Telegram is not configured; edition kept for a later delivery attempt")
            return result
        recipients = self._recipients()
        if not recipients:
            self._error("No subscribers yet: share the bot's link and have people press Start. Edition kept for later today.")
            result.outcome = "no_subscribers"
            return result

        now = utcnow()
        channel = self.s.telegram.channel_id
        edition["status"] = "delivering"
        deliveries = edition.setdefault("deliveries", {})
        items = sorted(edition["chunks"], key=lambda c: c["index"])
        todo: list[tuple[dict, dict]] = []
        for sub in recipients:
            record = deliveries.setdefault(sub["chat_id"], {"sent": {}, "status": "pending", "attempts": 0})
            if record["status"] not in ("done", "failed"):
                record["attempts"] += 1
                todo.append((sub, record))
        stopped: set[str] = set()
        errors: list[str] = []

        def failed(sub: dict, record: dict, exc: TelegramError, what: str) -> None:
            record["last_error"] = self.s.secrets.redact(str(exc))[:300]
            stopped.add(sub["chat_id"])
            if sub["chat_id"] == channel:
                errors.append(f"channel {channel}: {what}: {exc}")
                if exc.permanent:  # e.g. the bot is not an admin there: fix it, the subscribers still get theirs
                    record["status"] = "failed"
            elif exc.recipient_gone:
                deactivate(self.state, sub["chat_id"], "unreachable (blocked bot or left)", now)
                record["status"] = "recipient_gone"
            else:
                errors.append(f"{masked(sub)}: {what}: {exc}")

        for item in items:
            idx = str(item["index"])
            batch = [(sub, rec) for sub, rec in todo if sub["chat_id"] not in stopped and idx not in rec["sent"]]

            def on_item(pair, outcome, idx=idx, item=item) -> None:
                sub, record = pair
                if isinstance(outcome, TelegramError):
                    failed(sub, record, outcome, f"message {item['index'] + 1}")
                else:
                    record["sent"][idx] = outcome.message_id
                    self._track_poll(edition, item, getattr(outcome, "poll_id", None))

            self._broadcast(batch, lambda pair, item=item: self._send_item(pair[0]["chat_id"], item), on_item)
            self._save()

        # Files come last. The first send uploads each; everyone else gets it
        # by Telegram's file id.
        for doc_key, content, filename, caption in self._documents(edition):
            batch = [(sub, rec) for sub, rec in todo if sub["chat_id"] not in stopped and not rec.get(f"{doc_key}_message_id")]
            info = edition.setdefault("pdf" if doc_key == "pdf" else "monthly_pdf", {})

            def send_doc(pair, content=content, filename=filename, caption=caption, info=info):
                try:
                    return self.telegram.send_document(pair[0]["chat_id"], content, filename, caption, file_id=info.get("file_id"))
                except TelegramError as exc:
                    if not info.get("file_id") or exc.recipient_gone:
                        raise
                    return self.telegram.send_document(pair[0]["chat_id"], content, filename, caption)  # stale file id: upload

            def on_doc(pair, outcome, doc_key=doc_key, info=info) -> None:
                sub, record = pair
                if isinstance(outcome, TelegramError):
                    failed(sub, record, outcome, doc_key.upper())
                else:
                    record[f"{doc_key}_message_id"] = outcome.message_id
                    if outcome.file_id and not info.get("file_id"):
                        info["file_id"] = outcome.file_id

            if batch and not info.get("file_id"):
                self._broadcast(batch[:1], send_doc, on_doc)
                batch = batch[1:]
            self._broadcast(batch, send_doc, on_doc)

        for sub, record in todo:
            if sub["chat_id"] not in stopped and record["status"] not in ("recipient_gone", "failed"):
                record["status"] = "done"
        for err in errors[:20]:
            self._error(f"Delivery to {err}")
        if len(errors) > 20:
            self._error(f"… and {len(errors) - 20} more delivery errors")
        self._save()

        expected = {r["chat_id"] for r in self._recipients()}
        pending = [cid for cid in expected if deliveries.get(cid, {}).get("status") not in ("done", "failed")]
        delivered_to = [cid for cid, r in deliveries.items() if r.get("status") == "done"]
        if pending:
            edition["last_delivery_error"] = f"{len(pending)} recipient(s) not yet delivered"
            self._save()
            return result  # stays "delivering"; the next run resends only what is missing
        if not delivered_to:
            edition["status"] = "ready"
            self._error("Every recipient was unreachable; edition not delivered")
            self._save()
            result.outcome = "no_subscribers"
            return result

        edition["status"] = "delivered"
        edition["delivered_at"] = iso(utcnow())
        edition["recipients"] = len([c for c in delivered_to if c != channel])
        if channel:
            edition["channel_posted"] = deliveries.get(channel, {}).get("status") == "done"
        for chunk in edition["chunks"]:
            chunk.pop("text", None)  # rendered copy lives in the output artifact
        # Per-message ids are only needed to resume; keep the state file small.
        edition["deliveries"] = {cid: {"status": r.get("status")} for cid, r in deliveries.items()}
        for eid in edition.get("story_event_ids", []):
            if eid in self.state["events"]:
                self.state["events"][eid]["status"] = "included"
                self.state["events"][eid]["included_in"] = key
        self._record_digest(edition)
        # Only quizzes that actually went out are remembered (30 days).
        record_mcqs(self.state, edition.get("edition_date") or key[:10],
                    list(edition.get("mcqs") or []) + list((edition.get("weekly") or {}).get("mcqs") or []))
        self.state["last_successful_edition"] = key
        self._save()
        result.outcome = "delivered"
        return result

    def _fail(self, edition: dict, ed_date: date, reason: str, unprocessed: int) -> RunResult:
        key = edition["date"]
        edition.update(status="failed", failure_reason=reason, unprocessed_candidates=unprocessed)
        result = RunResult(outcome="failed", edition_date=key, partial=True)
        notice = render_failure_notice(ed_date, reason, unprocessed)
        if self.dry_run:
            self._write_output(key, [notice], edition)
            result.outcome = "dry_run"
            return result
        if edition.get("failure_notified"):
            log.info("Failure already notified for %s", key)
            result.outcome = "failure_notified"
            return result
        recipients = self._recipients() if self.telegram is not None else []
        if not recipients:
            self._error(f"Edition failed ({reason}) and there is nobody to notify")
            return result
        delivered = 0
        for sub in recipients:
            try:
                self.telegram.send_message(sub["chat_id"], notice)
                delivered += 1
            except TelegramError as exc:
                if exc.recipient_gone:
                    deactivate(self.state, sub["chat_id"], "unreachable (blocked bot or left)", utcnow())
                else:
                    self._error(f"Could not send failure notice to {masked(sub)}: {exc}")
        if delivered:
            edition["failure_notified"] = True
            result.outcome = "failure_notified"
        return result


def _preview(item: dict) -> str:
    """Plain text of an edition item for the output file."""
    if item.get("kind") in ("quiz", "poll"):
        poll = item["poll"]
        marks = ["✓" if i == poll.get("correct_option_id") else "•" for i in range(len(poll["options"]))]
        lines = [f"[{'কুইজ' if item['kind'] == 'quiz' else 'পোল'}] {poll['question']}"]
        lines += [f"  {m} {o}" for m, o in zip(marks, poll["options"])]
        if poll.get("explanation"):
            lines.append(f"  💡 {poll['explanation']}")
        return "\n".join(lines)
    return item.get("text", "")


def poll_results(state: dict, edition_key: str, index: int) -> tuple[list[int], int]:
    """Summed option counts and voters over every copy of one poll item."""
    totals: list[int] = []
    voters = 0
    for entry in (state.get("polls") or {}).values():
        if entry.get("e") == edition_key and entry.get("i") == index:
            counts = entry.get("c") or []
            totals = [a + b for a, b in zip(totals + [0] * len(counts), counts + [0] * len(totals))][: max(len(totals), len(counts))]
            voters += int(entry.get("n") or 0)
    return totals, voters


def health_report(state: dict, today: date, settings) -> str:
    """The owner's weekly report (Telegram HTML)."""
    from statistics import median

    tz = get_tz(settings.edition.timezone)
    first = today - timedelta(days=6)
    lines = [f"🩺 <b>Weekly health report</b> — {first.isoformat()} to {today.isoformat()} <i>(only you get this)</i>", ""]
    lines.append("<b>Deliveries</b>")
    for key in sorted(state.get("editions", {})):
        ed = state["editions"][key]
        day = ed.get("edition_date") or key[:10]
        if not first.isoformat() <= day <= today.isoformat():
            continue
        at = parse_iso(ed.get("delivered_at"))
        when = at.astimezone(tz).strftime("%H:%M") if at else "—"
        lines.append(f"• {esc(key)}: {esc(ed.get('status', '?'))} {when}, {len(ed.get('story_event_ids') or [])} stories, {len(ed.get('mcqs') or [])} MCQs")
    lags = [x for d, v in (state.get("schedule") or {}).get("days", {}).items() if d >= first.isoformat() for x in v.get("lag_minutes") or []]
    failed = sum(int(v.get("failed_runs") or 0) for d, v in (state.get("schedule") or {}).get("days", {}).items() if d >= first.isoformat())
    if lags:
        lines.append(f"GitHub start lag: {min(lags) // 60}h{min(lags) % 60:02d}–{max(lags) // 60}h{max(lags) % 60:02d} (median {int(median(lags)) // 60}h{int(median(lags)) % 60:02d}); failed runs: {failed}")
    runs = [r for r in state.get("runs", []) if (r.get("started_at") or "") >= first.isoformat() and not r.get("dry_run")]
    cost = sum(float(r.get("estimated_cost_usd") or 0) for r in runs)
    lines.append(f"OpenAI cost (estimate): ${cost:.2f} over {len(runs)} runs")
    subs = list((state.get("subscribers") or {}).values())
    joined = sum(1 for s in subs if (s.get("joined_at") or "") >= first.isoformat())
    left = sum(1 for s in subs if (s.get("left_at") or "") >= first.isoformat())
    lines.append(f"Subscribers: {sum(1 for s in subs if s.get('status') == 'active')} active (+{joined} / −{left} this week)")
    bad = [f"{k} ({v.get('consecutive_failures')})" for k, v in (state.get("source_health") or {}).items() if v.get("consecutive_failures")]
    lines.append("Sources failing: " + (esc(", ".join(bad)) if bad else "none"))
    col = (state.get("collection") or {}).get("last") or {}
    if col:
        lines.append(f"Last collection: {esc(col.get('at', '?'))}, {col.get('new_articles', 0)} new articles")
    stories = [s for _day, s in entries_between(state, first, today)]  # damaged records skipped
    if stories:
        with_gk = sum(1 for s in stories if s.get("g"))
        lines.append(f"Static GK: {with_gk}/{len(stories)} stories had verified GK")
    useful, quiz = [], []
    for key, ed in state.get("editions", {}).items():
        day = ed.get("edition_date") or key[:10]
        if not first.isoformat() <= day <= today.isoformat():
            continue
        for item in ed.get("chunks") or []:
            counts, voters = poll_results(state, key, item.get("index"))
            if not voters:
                continue
            options = item.get("poll", {}).get("options", [])
            if item.get("kind") == "poll":
                useful.extend((c, options[i]) for i, c in enumerate(counts[: len(options) - 1]) if c)
            elif item.get("kind") == "quiz" and item["poll"].get("correct_option_id") is not None:
                right = counts[item["poll"]["correct_option_id"]] if item["poll"]["correct_option_id"] < len(counts) else 0
                quiz.append((right, voters))
    if useful:
        top = sorted(useful, reverse=True)[:3]
        lines.append("<b>Most useful (reader votes)</b>")
        lines.extend(f"• {c} — {esc(o)}" for c, o in top)
    if quiz:
        right, total = sum(r for r, _ in quiz), sum(t for _, t in quiz)
        lines.append(f"Quiz: {right}/{total} answers correct ({100 * right // max(total, 1)}%) over {len(quiz)} questions")
    return "\n".join(lines)
