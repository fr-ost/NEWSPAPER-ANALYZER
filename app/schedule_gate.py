"""Scheduled-tick gate. Standard library only: it runs before ``pip install``.

GitHub starts this repository's scheduled workflows hours late (by 4-6 hours
in November, 13-22 hours in December, by a different amount every time), so
no cron time can be trusted to land near 08:00. The workflow fires a cheap
"tick" many times a day instead, and each tick runs ``check``, which reads the
committed state and the local clock (edition.timezone) and decides what that
tick does:

- overnight, from ``schedule.overnight_from`` the evening before until the
  *build time* (``schedule.build_lead_minutes`` before
  ``edition.delivery_time``): start an overnight wait (see below);
- from the build time until ``delivery_time``: build today's edition now; the
  job holds it and sends it at ``delivery_time``;
- from ``delivery_time`` to ``schedule.deliver_until``: send today's edition
  now if it hasn't gone out (the fallback when no wait got through);
- otherwise: collect the feeds if the last collection is at least
  ``schedule.collect_every_hours`` old (no AI calls; it also answers /start).

Overnight wait (``sleep`` and ``wake``, run by the workflow's ``wait`` job):
the job sleeps on GitHub's runner until the build time, then the briefing job
builds the edition with the morning's news and sends it at 08:00, so delivery
no longer depends on a late tick landing near 08:00. A job may run for at most
6 hours, so a longer wait is split into equal legs of at most
``schedule.max_sleep_minutes``: after each leg the job starts a fresh run of the
workflow (``relay`` mode) that waits the next one, and the hand-over also
collects the feeds, so the night's news is read every couple of hours.
Waits happen only inside the overnight window, so a chain always ends at the
build time, and a job that woke without having slept at least
``MIN_SLEEP_BEFORE_HANDOVER`` never hands over (no runaway loop). Waiting jobs
share a concurrency group: one waits, the newest later tick queues behind it
as a backup. Overnight waits only run on a public repository (free Actions
minutes; ``REPO_VISIBILITY``), unless the OVERNIGHT_WAIT repository variable
says "on" ("off" disables them).

Without the overnight wait the earlier behaviour applies: the first tick after
``schedule.prepare_from`` builds and holds the edition, and a tick landing at
most ``schedule.max_wait_minutes`` before ``delivery_time`` waits and sends it.

The briefing job is idempotent (it re-reads the latest state and never sends
an edition twice), so an unnecessary "yes" costs a minute, never a duplicate.
If anything here goes wrong, the gate says yes and lets the app decide.

``record`` runs at the end of every gated (and ``deliver``) job, even a failed
one, and counts the day's runs and failures, so a persistent failure stops
after ``schedule.max_runs_per_day`` failed runs instead of retrying every
tick. A built edition is never stranded by that limit.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import sys
import time
from dataclasses import dataclass, replace
from datetime import date, datetime, time as dtime, timedelta, timezone

from .config import ConfigError, Settings, load_settings
from .util import get_tz, iso, parse_iso, utcnow

KEEP_DAYS = 10
MAX_LAGS_KEPT = 12
# A wait that ends early (e.g. a broken clock) must not start a new run at
# once: only a job that really waited this long may hand over.
MIN_SLEEP_BEFORE_HANDOVER = 30 * 60
HEARTBEAT_SECONDS = 30 * 60
TEST_SLEEP_SECONDS = 20
_OFF = ("off", "false", "0", "no")
_ON = ("on", "true", "1", "yes")


@dataclass(frozen=True)
class Decision:
    run: bool
    reason: str
    # A crash in this run should be reported to the owner (last chance today).
    notify_on_failure: bool = False
    # No briefing work, but the feeds are due to be collected (no AI calls).
    collect: bool = False
    # Start an overnight wait (the workflow's wait job) for the build time.
    sleep: bool = False


@dataclass(frozen=True)
class Wake:
    # Build/deliver now (the briefing job runs in "scheduled" mode).
    go: bool
    # Still before the build time: start a fresh run that keeps waiting.
    handover: bool
    reason: str


def _at(day: date, hhmm: str, tz) -> datetime:
    hh, mm = (int(x) for x in hhmm.split(":"))
    return datetime.combine(day, dtime(hh, mm), tzinfo=tz)


def build_time(day: date, settings: Settings, tz) -> datetime:
    """When ``day``'s edition is built: delivery_time minus the build lead."""
    return _at(day, settings.edition.delivery_time, tz) - timedelta(minutes=settings.schedule.build_lead_minutes)


def overnight_target(local: datetime, settings: Settings) -> datetime | None:
    """The build time an overnight wait starting at ``local`` (an aware time
    in edition.timezone) waits for, or None outside the overnight window."""
    start = settings.schedule.overnight_from
    if not start:
        return None
    tz = local.tzinfo
    day = local.date()
    evening = start > settings.edition.delivery_time  # window opens the evening before
    build_today = build_time(day, settings, tz)
    if local < build_today:
        return build_today if evening or _at(day, start, tz) <= local else None
    if evening and local >= _at(day, start, tz):
        return build_time(day + timedelta(days=1), settings, tz)
    return None


def overnight_enabled(settings: Settings | None, require_public: bool) -> tuple[bool, str]:
    """Whether overnight waits may run, and why (for the log)."""
    if settings is None or not settings.schedule.overnight_from:
        return False, "overnight wait off (schedule.overnight_from is empty)"
    switch = os.environ.get("OVERNIGHT_WAIT", "").strip().lower()
    if switch in _OFF:
        return False, "overnight wait off (OVERNIGHT_WAIT repository variable)"
    if switch in _ON or not require_public:
        return True, "overnight wait on"
    visibility = os.environ.get("REPO_VISIBILITY", "").strip().lower()
    if visibility == "public":
        return True, "overnight wait on (public repository: free Actions minutes)"
    return False, (
        f"overnight wait off: repository visibility is {visibility or 'unknown'}, and a private "
        "repository pays for the waiting minutes (set the OVERNIGHT_WAIT variable to 'on' to override)"
    )


def day_log(state: dict, key: str) -> dict:
    days = (state.get("schedule") or {}).get("days") if isinstance(state.get("schedule"), dict) else None
    entry = days.get(key) if isinstance(days, dict) else None
    return entry if isinstance(entry, dict) else {}


def _int(value) -> int:
    return value if isinstance(value, int) and not isinstance(value, bool) else 0


def decide(state: dict | None, now: datetime, settings: Settings, overnight: bool = False) -> Decision:
    """What a scheduled tick at ``now`` should do, given the committed state:
    briefing work or an overnight wait if there is any, else a feed collection
    when one is due."""
    decision = _briefing_decision(state, now, settings, overnight)
    hours = settings.schedule.collect_every_hours
    if decision.run or decision.sleep or hours <= 0 or not isinstance(state, dict):
        return decision
    last = parse_iso(((state.get("collection") or {}) if isinstance(state.get("collection"), dict) else {}).get("last_at"))
    if last is not None and now - last < timedelta(hours=hours):
        return decision
    since = f"last {(now - last).total_seconds() / 3600:.1f} h ago" if last else "never collected"
    return replace(decision, reason=f"{decision.reason}; collect the feeds ({since})", collect=True)


def _briefing_decision(state: dict | None, now: datetime, settings: Settings, overnight: bool = False) -> Decision:
    cfg = settings.schedule
    delivery = settings.edition.delivery_time
    tz = get_tz(settings.edition.timezone)
    local = now.astimezone(tz)
    day = local.date()
    key = day.isoformat()
    start = _at(day, cfg.prepare_from, tz)
    release = _at(day, delivery, tz)
    build_at = build_time(day, settings, tz)
    until = _at(day, cfg.deliver_until, tz)
    late = local >= release + timedelta(hours=2)
    target = overnight_target(local, settings) if overnight else None

    def wait_for(t: datetime) -> str:
        return f"overnight wait: a job waits until the build time ({t:%H:%M}), then builds and sends at {delivery}"

    if not isinstance(state, dict):
        if target is not None:
            return Decision(False, f"saved state is missing or unreadable; {wait_for(target)}", sleep=True)
        if start <= local < until:
            return Decision(True, "saved state is missing or unreadable; letting the app decide", late)
        return Decision(False, "outside the briefing window")

    editions = state.get("editions") if isinstance(state.get("editions"), dict) else {}

    def edition_of(d: date) -> dict:
        ed = editions.get(d.isoformat())
        return ed if isinstance(ed, dict) else {}

    edition = edition_of(day)
    status = edition.get("status")
    log = day_log(state, key)
    failed = _int(log.get("failed_runs"))
    notify = not log.get("crash_notified") and (failed + 1 >= cfg.max_runs_per_day or late)
    built = status in ("ready", "delivering") and bool(edition.get("chunks"))
    # Stop retrying a failing build; a built edition gets twice as many tries
    # to go out (e.g. Telegram briefly down) before the day is given up.
    given_up = failed >= cfg.max_runs_per_day * (2 if built else 1)

    if target is not None and target.date() != day and (status == "delivered" or local >= until or given_up):
        # Evening, today's edition is done with (sent, too late, or given up
        # after repeated failures): tonight's wait is for tomorrow's.
        if edition_of(target.date()).get("status") == "delivered":
            return Decision(False, f"tomorrow's edition ({target.date()}) was already delivered")
        return Decision(False, wait_for(target), sleep=True)
    if status == "delivered":
        return Decision(False, f"today's edition ({key}) was already delivered")
    if local >= until:
        return Decision(False, f"too late: an unsent edition is skipped after {cfg.deliver_until}")
    if given_up:
        return Decision(False, f"{failed} failed runs today (limit {cfg.max_runs_per_day}); see the last run's log")
    if local < build_at:
        if target is not None:
            return Decision(False, wait_for(target), sleep=True)
        if local < start:
            return Decision(False, f"too early: today's edition is built from {cfg.prepare_from}")
        if not built:
            return Decision(True, f"prepare: build today's edition now and hold it until {delivery}", notify)
        left = (release - local).total_seconds() / 60
        if left <= cfg.max_wait_minutes:
            return Decision(True, f"edition ready, release in {left:.0f} min: the job waits and sends it on time", notify)
        return Decision(False, f"edition ready and held until {delivery} ({left:.0f} min)")
    if local < release:
        left = (release - local).total_seconds() / 60
        what = "edition ready" if built else "build today's edition now"
        return Decision(True, f"{what}; the job waits {left:.0f} min and sends it at {delivery}", notify)
    return Decision(True, "deliver the held edition" if built else "build and deliver today's edition", notify)


def sleep_plan(now: datetime, settings: Settings, overnight: bool = True) -> tuple[float, str]:
    """How long an overnight wait starting at ``now`` sleeps in this job, and why."""
    local = now.astimezone(get_tz(settings.edition.timezone))
    target = overnight_target(local, settings) if overnight else None
    if target is None:
        return 0.0, "not in the overnight window: nothing to wait for"
    left = (target - local).total_seconds()
    cap = settings.schedule.max_sleep_minutes * 60
    if left > cap:
        # Equal legs of at most the cap: every hand-over also collects the feeds
        # (they show only their newest ~10 items), so the night's news is read
        # every couple of hours, and the last leg ends at the build time rather
        # than handing over just before it. A leg is always longer than cap/2.
        legs = math.ceil(left / cap)
        leg = left / legs
        return leg, (
            f"the build time ({target:%H:%M}) is {_fmt(timedelta(seconds=left))} away: waiting {_fmt(timedelta(seconds=leg))} "
            f"(1 of {legs} equal legs), then handing over to a fresh run, which also collects the feeds"
        )
    return max(left, 0.0), f"waiting {_fmt(timedelta(seconds=left))} until the build time ({target:%H:%M})"


def wake(state: dict | None, now: datetime, settings: Settings, slept_seconds: float, overnight: bool = True) -> Wake:
    """What a finished overnight wait does: build now, keep waiting in a fresh
    run, or nothing (already delivered, or outside the briefing window)."""
    decision = _briefing_decision(state, now, settings, overnight)
    if decision.sleep:
        if slept_seconds < MIN_SLEEP_BEFORE_HANDOVER:
            return Wake(False, False, f"woke before the build time after waiting only {int(slept_seconds)} s; not handing over (the next tick starts a new wait)")
        return Wake(False, True, f"still before the build time: handing over to a fresh run ({decision.reason})")
    return Wake(decision.run, False, decision.reason)


def tick_lag(cron: str, now: datetime) -> timedelta | None:
    """How late this tick started: ``now`` minus the latest time a daily
    ``"M H * * *"`` cron (UTC) was due. None for any other cron shape."""
    try:
        minute, hour, dom, month, dow = (cron or "").split()
        if (dom, month, dow) != ("*", "*", "*"):
            return None
        m, h = int(minute), int(hour)
        due = now.astimezone(timezone.utc).replace(hour=h, minute=m, second=0, microsecond=0)
    except ValueError:
        return None
    if due > now:
        due -= timedelta(days=1)
    return now - due


def read_state(path) -> dict | None:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def record(settings: Settings, now: datetime, job_status: str, crash_notified: bool, lag_minutes: int | None) -> str:
    """Count a finished gated run in state (committed by the next step)."""
    from .state import SCHEMA_VERSION, write_public_json

    path = settings.state_path
    state = read_state(path)
    if state is None:
        return "no readable state file; run not recorded"
    if state.get("schema_version") != SCHEMA_VERSION:
        return f"state schema {state.get('schema_version')!r} != {SCHEMA_VERSION}; run not recorded"
    key = now.astimezone(get_tz(settings.edition.timezone)).date().isoformat()
    sched = state.get("schedule") if isinstance(state.get("schedule"), dict) else {}
    days = sched.get("days") if isinstance(sched.get("days"), dict) else {}
    entry = days.get(key) if isinstance(days.get(key), dict) else {}
    entry["runs"] = _int(entry.get("runs")) + 1
    if job_status != "success":
        entry["failed_runs"] = _int(entry.get("failed_runs")) + 1
    entry["last_run_at"] = iso(now)
    entry["last_job_status"] = (job_status or "unknown")[:20]
    if lag_minutes is not None:
        entry["lag_minutes"] = ([x for x in entry.get("lag_minutes") or [] if isinstance(x, int)] + [lag_minutes])[-MAX_LAGS_KEPT:]
    if crash_notified:
        entry["crash_notified"] = True
    days[key] = entry
    cutoff = (date.fromisoformat(key) - timedelta(days=KEEP_DAYS)).isoformat()
    sched["days"] = {k: v for k, v in days.items() if k >= cutoff}
    state["schedule"] = sched
    # Only the run counter changes: the file is rewritten as it is, so an
    # encrypted subscriber file and its stub are left untouched.
    write_public_json(path, state)
    return f"run {entry['runs']} today recorded ({entry['last_job_status']}; {_int(entry.get('failed_runs'))} failed of {settings.schedule.max_runs_per_day} allowed)"


def _fmt(delta: timedelta) -> str:
    minutes = int(delta.total_seconds() // 60)
    return f"{minutes // 60} h {minutes % 60:02d} min"


def _write_outputs(values: dict[str, str]) -> None:
    path = os.environ.get("GITHUB_OUTPUT")
    if not path:
        return
    with open(path, "a", encoding="utf-8") as fh:
        for k, v in values.items():
            fh.write(f"{k}={v}\n")


def _sleep(seconds: float) -> None:
    """Sleep, printing a line every half hour so the log shows the job is alive."""
    end = time.monotonic() + seconds
    while (left := end - time.monotonic()) > 0:
        time.sleep(min(left, HEARTBEAT_SECONDS))
        if end - time.monotonic() > 0:
            print(f"... still waiting ({_fmt(timedelta(seconds=end - time.monotonic()))} left, {utcnow():%H:%M} UTC)", flush=True)


def cmd_check(settings: Settings | None, now: datetime) -> int:
    cron = os.environ.get("TICK_CRON", "")
    lag = tick_lag(cron, now)
    overnight, why = overnight_enabled(settings, require_public=True)
    if settings is None:
        decision = Decision(True, "configuration unreadable; letting the app decide", True)
    else:
        try:
            decision = decide(read_state(settings.state_path), now, settings, overnight)
        except Exception as exc:  # the gate must never block the briefing
            decision = Decision(True, f"gate error ({type(exc).__name__}); letting the app decide", True)
    local = now.astimezone(get_tz(settings.edition.timezone if settings else "Asia/Dhaka"))
    started = f"started {now.astimezone(timezone.utc):%H:%M} UTC ({local:%H:%M} local)"
    when = f"tick '{cron}' {started}, {_fmt(lag)} after it was due" if lag is not None else f"tick {started}"
    verdict = "RUN" if decision.run else "WAIT" if decision.sleep else "COLLECT" if decision.collect else "skip"
    print(f"::notice title=Schedule gate::{verdict}: {decision.reason} [{when}; {why}]")
    _write_outputs(
        {
            "run": "true" if decision.run else "false",
            "collect": "true" if decision.collect and not decision.run and not decision.sleep else "false",
            "notify": "true" if decision.notify_on_failure and decision.run else "false",
            "sleep": "true" if decision.sleep and not decision.run else "false",
            "lag_minutes": str(int(lag.total_seconds() // 60)) if lag is not None else "",
        }
    )
    return 0


def cmd_sleep(settings: Settings | None, now: datetime, test: bool = False) -> int:
    """Sleep until the build time (at most schedule.max_sleep_minutes)."""
    overnight, why = overnight_enabled(settings, require_public=False)
    if test:
        seconds, reason = float(TEST_SLEEP_SECONDS), f"test: waiting {TEST_SLEEP_SECONDS} s, then handing over to a 'status' run"
    elif settings is None:
        seconds, reason = 0.0, "configuration unreadable; not waiting"
    else:
        seconds, reason = sleep_plan(now, settings, overnight)
        reason = f"{reason} ({why})"
    print(f"::notice title=Overnight wait::{reason}", flush=True)
    _write_outputs({"planned": str(int(seconds))})
    started = time.monotonic()
    if seconds > 0:
        _sleep(seconds + 5)  # land just after the build time, never just before it
    slept = int(time.monotonic() - started)
    _write_outputs({"slept": str(slept)})
    print(f"Waited {_fmt(timedelta(seconds=slept))}.")
    return 0


def cmd_wake(settings: Settings | None, now: datetime, slept: float, test: bool = False) -> int:
    """After the wait: build now, hand over to a fresh run, or stop."""
    if test:
        result = Wake(False, True, "test: handing over to a fresh run ('status' mode, which changes nothing)")
    elif settings is None:
        result = Wake(True, False, "configuration unreadable; letting the app decide")
    else:
        overnight, _why = overnight_enabled(settings, require_public=False)
        try:
            result = wake(read_state(settings.state_path), now, settings, slept, overnight)
        except Exception as exc:  # never strand the edition over a bookkeeping error
            result = Wake(True, False, f"wake error ({type(exc).__name__}); letting the app decide")
    verdict = "BUILD NOW" if result.go else "HAND OVER" if result.handover else "stop"
    print(f"::notice title=Overnight wait::{verdict}: {result.reason}")
    _write_outputs({"go": "true" if result.go else "false", "handover": "true" if result.handover else "false"})
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python3 -m app.schedule_gate")
    sub = parser.add_subparsers(dest="command", required=True)
    check = sub.add_parser("check", help="decide what this scheduled tick does")
    check.add_argument("--now", help="pretend time (ISO 8601, for testing)")
    rec = sub.add_parser("record", help="count a finished gated run in state")
    rec.add_argument("--job-status", default="unknown")
    rec.add_argument("--crash-notified", default="false")
    rec.add_argument("--lag-minutes", default="")
    slp = sub.add_parser("sleep", help="overnight wait: sleep until the build time (at most schedule.max_sleep_minutes)")
    slp.add_argument("--test", action="store_true", help="sleep a few seconds only (checks the hand-over)")
    wk = sub.add_parser("wake", help="after an overnight wait: build now, hand over, or stop")
    wk.add_argument("--slept", default="0", help="seconds the wait actually lasted")
    wk.add_argument("--test", action="store_true")
    for p in (slp, wk):
        p.add_argument("--now", help="pretend time (ISO 8601, for testing)")
    args = parser.parse_args(argv)
    now = datetime.fromisoformat(args.now) if getattr(args, "now", None) else utcnow()
    try:
        settings = load_settings()
    except ConfigError as exc:
        print(f"Configuration error: {exc}", file=sys.stderr)
        settings = None
    if args.command == "check":
        return cmd_check(settings, now)
    if args.command == "sleep":
        return cmd_sleep(settings, now, args.test)
    if args.command == "wake":
        slept = float(args.slept) if args.slept.strip().replace(".", "", 1).isdigit() else 0.0
        return cmd_wake(settings, now, slept, args.test)
    if settings is None:
        return 0  # never fail the job over bookkeeping
    lag = int(args.lag_minutes) if args.lag_minutes.strip().lstrip("-").isdigit() else None
    try:
        print(record(settings, now, args.job_status, args.crash_notified.strip().lower() == "true", lag))
    except Exception as exc:  # bookkeeping must never fail the job
        print(f"Could not record the run: {type(exc).__name__}: {exc}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
