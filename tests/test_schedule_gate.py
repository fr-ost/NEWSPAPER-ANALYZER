"""The scheduled-tick gate: what each (late, unpredictable) GitHub tick does."""

import json
import math
from dataclasses import replace
from datetime import datetime, timedelta, timezone

import pytest

from app import __main__ as cli
from app import schedule_gate as gate
from app.schedule_gate import MIN_SLEEP_BEFORE_HANDOVER, decide, main as gate_main, overnight_target, record, sleep_plan, tick_lag, wake

from .conftest import FakeTelegram

UTC = timezone.utc


def dhaka(hh: int, mm: int = 0, day: int = 31) -> datetime:
    """A UTC instant for HH:MM Asia/Dhaka on 2026-10-<day>."""
    return datetime(2026, 10, day, hh, mm, tzinfo=UTC) - timedelta(hours=6)


def state_with(edition: dict | None = None, failed: int = 0, crash_notified: bool = False, key: str = "2026-10-31") -> dict:
    state = {"schema_version": 2, "editions": {}, "schedule": {"days": {}}}
    if edition is not None:
        state["editions"][key] = {"date": key, **edition}
    if failed or crash_notified:
        state["schedule"]["days"][key] = {"runs": failed + 1, "failed_runs": failed, "crash_notified": crash_notified}
    return state


READY = {"status": "ready", "chunks": [{"index": 0, "text": "x"}]}


@pytest.mark.parametrize(
    "when, edition, expected",
    [
        (dhaka(1, 30), None, False),  # too early: tonight's news isn't in
        (dhaka(4, 59), None, False),
        (dhaka(5, 7), None, True),  # prepare and hold
        (dhaka(6, 37), READY, False),  # built, release 83 min away: nothing to do
        (dhaka(7, 10), READY, True),  # built, release 50 min away: wait and send on time
        (dhaka(7, 25), None, True),  # build time: build now, wait, send at 08:00
        (dhaka(7, 31), READY, True),  # built, release 29 min away: wait and send on time
        (dhaka(7, 41), None, True),  # not built yet: build now (sends at 08:00 if done in time)
        (dhaka(8, 7), READY, True),  # deliver
        (dhaka(8, 7), None, True),  # nothing prepared: build and send
        (dhaka(8, 7), {"status": "delivered"}, False),
        (dhaka(9, 30), {"status": "delivering", "chunks": [{"index": 0}]}, True),  # finish a partial delivery
        (dhaka(9, 30), {"status": "failed", "attempts": 1}, True),  # retry a failed build
        (dhaka(9, 30), {"status": "building"}, True),  # a crashed build
        (dhaka(22, 5), None, False),  # too late today
    ],
)
def test_decision_table(settings, when, edition, expected):
    d = decide(state_with(edition), when, settings)
    assert d.run is expected, d.reason


def test_failed_runs_are_capped_per_day(settings):
    assert decide(state_with(None, failed=4), dhaka(9), settings).run is True
    d = decide(state_with(None, failed=5), dhaka(9), settings)
    assert d.run is False and "5 failed runs" in d.reason
    # A new day starts a fresh count.
    assert decide(state_with(None, failed=5, key="2026-10-30"), dhaka(9), settings).run is True
    # A built edition is never stranded by the build limit: it gets more tries to go out.
    assert decide(state_with(READY, failed=5), dhaka(9), settings).run is True
    assert decide(state_with(READY, failed=10), dhaka(9), settings).run is False


def test_crash_notice_only_on_the_last_chance(settings):
    assert decide(state_with(None), dhaka(8, 7), settings).notify_on_failure is False
    assert decide(state_with(None, failed=4), dhaka(8, 7), settings).notify_on_failure is True  # 5th = last chance
    assert decide(state_with(None, failed=1), dhaka(10, 30), settings).notify_on_failure is True  # 2h+ late
    assert decide(state_with(None, failed=4, crash_notified=True), dhaka(8, 7), settings).notify_on_failure is False


def test_missing_or_garbage_state_fails_open_inside_the_window(settings):
    assert decide(None, dhaka(8, 7), settings).run is True
    assert decide(None, dhaka(3), settings).run is False
    assert decide({"editions": "garbage", "schedule": []}, dhaka(8, 7), settings).run is True


def test_manual_editions_do_not_count_as_the_scheduled_one(settings):
    state = state_with(None)
    state["editions"]["2026-10-31-m1"] = {"date": "2026-10-31-m1", "status": "delivered"}
    assert decide(state, dhaka(8, 7), settings).run is True


def test_tick_lag():
    now = datetime(2026, 10, 31, 2, 11, tzinfo=UTC)
    assert tick_lag("7 21 * * *", now) == timedelta(hours=5, minutes=4)  # yesterday 21:07 UTC
    assert tick_lag("7 2 * * *", now) == timedelta(minutes=4)
    assert tick_lag("7,37 2 * * *", now) is None
    assert tick_lag("", now) is None


def test_check_writes_github_outputs(settings, monkeypatch, tmp_path, capsys):
    monkeypatch.setenv("BCS_STATE_PATH", str(settings.state_path))
    out = tmp_path / "gh_output"
    monkeypatch.setenv("GITHUB_OUTPUT", str(out))
    monkeypatch.setenv("TICK_CRON", "7 21 * * *")
    assert gate_main(["check", "--now", dhaka(8, 11).isoformat()]) == 0
    values = dict(line.split("=", 1) for line in out.read_text().splitlines())
    assert values == {"run": "true", "collect": "false", "notify": "false", "sleep": "false", "lag_minutes": "304"}
    assert "5 h 04 min after it was due" in capsys.readouterr().out


def test_record_counts_runs_and_keeps_state_valid(settings):
    settings.state_path.parent.mkdir(parents=True)
    settings.state_path.write_text(json.dumps({**state_with(READY), "articles": {}, "events": {}}), encoding="utf-8")
    record(settings, dhaka(8, 9), "failure", False, 301)
    msg = record(settings, dhaka(8, 40), "success", True, 290)
    assert "run 2 today recorded (success; 1 failed of 5 allowed)" in msg
    data = json.loads(settings.state_path.read_text(encoding="utf-8"))
    day = data["schedule"]["days"]["2026-10-31"]
    assert day["runs"] == 2 and day["failed_runs"] == 1 and day["crash_notified"] is True and day["lag_minutes"] == [301, 290]
    assert data["editions"]["2026-10-31"]["status"] == "ready"  # nothing else touched


def test_record_never_creates_or_rewrites_unknown_state(settings):
    assert "not recorded" in record(settings, dhaka(8), "success", False, None)
    assert not settings.state_path.exists()
    settings.state_path.parent.mkdir(parents=True)
    settings.state_path.write_text(json.dumps({"schema_version": 99}), encoding="utf-8")
    assert "not recorded" in record(settings, dhaka(8), "success", False, None)
    assert json.loads(settings.state_path.read_text()) == {"schema_version": 99}


def test_record_prunes_old_days(settings):
    state = state_with(None)
    state["schedule"]["days"] = {"2026-10-01": {"runs": 3}, "2026-10-30": {"runs": 2}}
    settings.state_path.parent.mkdir(parents=True)
    settings.state_path.write_text(json.dumps({**state, "articles": {}, "events": {}}), encoding="utf-8")
    record(settings, dhaka(8), "success", False, None)
    days = json.loads(settings.state_path.read_text())["schedule"]["days"]
    assert set(days) == {"2026-10-30", "2026-10-31"}


def test_hold_waits_and_sends_on_time_when_release_is_close(monkeypatch, tmp_path):
    """`run --hold` landing at 07:45 builds, waits until 08:00, then sends."""
    clock = {"now": dhaka(7, 45, day=23) + timedelta(days=0)}
    slept = []

    def fake_sleep(seconds):
        slept.append(seconds)
        clock["now"] += timedelta(seconds=seconds)

    monkeypatch.setattr(cli, "utcnow", lambda: clock["now"])
    monkeypatch.setattr(cli, "_sleep", fake_sleep)
    tg = FakeTelegram()
    monkeypatch.setattr(cli, "make_telegram", lambda settings: tg)
    monkeypatch.setattr(cli, "make_fetcher", lambda settings: None)
    _offline_env(monkeypatch, tmp_path)
    assert cli.main(["run", "--hold", "--no-pdf"]) == 0
    result = json.loads((tmp_path / "out" / "run-result.json").read_text())
    assert result["outcome"] == "delivered" and tg.sent
    assert len(slept) == 1 and 14 * 60 <= slept[0] <= 15 * 60 + 1


def test_hold_does_not_wait_when_release_is_far(monkeypatch, tmp_path):
    clock = {"now": dhaka(6, 0, day=23)}
    monkeypatch.setattr(cli, "utcnow", lambda: clock["now"])
    monkeypatch.setattr(cli, "_sleep", lambda s: pytest.fail("must not wait 2 hours in a job"))
    tg = FakeTelegram()
    monkeypatch.setattr(cli, "make_telegram", lambda settings: tg)
    monkeypatch.setattr(cli, "make_fetcher", lambda settings: None)
    _offline_env(monkeypatch, tmp_path)
    assert cli.main(["run", "--hold", "--no-pdf"]) == 0
    assert json.loads((tmp_path / "out" / "run-result.json").read_text())["outcome"] == "prepared" and tg.sent == []


def _offline_env(monkeypatch, tmp_path):
    """Real CLI wiring, but sample feeds/articles and the mock model."""
    from app.__main__ import SAMPLE_DIR, offline_article_fetcher
    from app.collector import load_fixture_items

    monkeypatch.setenv("BCS_STATE_PATH", str(tmp_path / "state" / "state.json"))
    monkeypatch.setenv("BCS_OUTPUT_DIR", str(tmp_path / "out"))
    monkeypatch.setenv("LLM_PROVIDER", "mock")
    monkeypatch.setenv("LLM_FALLBACK", "none")
    monkeypatch.setenv("TELE_BOT_TOKEN", "123456:test-telegram-token")
    import app.pipeline as pipeline_mod

    monkeypatch.setattr(pipeline_mod, "collect", lambda sources, fetcher, now, max_items, max_bytes: load_fixture_items(sources, SAMPLE_DIR / "feeds", now, max_items))
    monkeypatch.setattr(cli, "extract_article", lambda fetcher, url, *a: offline_article_fetcher(cli.load_settings(), SAMPLE_DIR / "articles")(url))


def test_hold_that_expired_while_building_sends_now(monkeypatch, tmp_path):
    """The release time passes between the pipeline's check and the wait: send, don't exit."""
    clock = {"now": dhaka(7, 59, day=23)}

    def fake_sleep(seconds):
        assert seconds <= 1.5
        clock["now"] += timedelta(seconds=seconds)

    import app.pipeline as pipeline_mod

    real_run = pipeline_mod.Pipeline.run

    def slow_run(self, *args, **kwargs):
        result = real_run(self, *args, **kwargs)
        clock["now"] += timedelta(minutes=2)  # building took two minutes
        return result

    monkeypatch.setattr(pipeline_mod.Pipeline, "run", slow_run)
    monkeypatch.setattr(cli, "utcnow", lambda: clock["now"])
    monkeypatch.setattr(cli, "_sleep", fake_sleep)
    tg = FakeTelegram()
    monkeypatch.setattr(cli, "make_telegram", lambda settings: tg)
    monkeypatch.setattr(cli, "make_fetcher", lambda settings: None)
    _offline_env(monkeypatch, tmp_path)
    assert cli.main(["run", "--hold", "--no-pdf"]) == 0
    assert json.loads((tmp_path / "out" / "run-result.json").read_text())["outcome"] == "delivered" and tg.sent


# --- Overnight wait: a job sleeps on GitHub's runner until the build time ---

def delivered_on(key: str) -> dict:
    return state_with({"status": "delivered"}, key=key)


@pytest.mark.parametrize(
    "when, state, run, sleep",
    [
        (dhaka(21, 30, day=30), delivered_on("2026-10-30"), False, True),  # evening: wait for tomorrow
        (dhaka(20, 50, day=30), delivered_on("2026-10-30"), False, False),  # before overnight_from
        (dhaka(21, 30, day=30), state_with(None, key="2026-10-30"), True, False),  # today's still unsent: send it now
        (dhaka(22, 30, day=30), state_with(None, key="2026-10-30"), False, True),  # today's skipped: wait for tomorrow
        (dhaka(0, 40), state_with(None), False, True),
        (dhaka(5, 30), state_with(None), False, True),  # no early build: wait, build fresh at 07:15
        (dhaka(7, 0), state_with(READY), False, True),  # built by a manual run: still wait, then send at 08:00
        (dhaka(7, 15), state_with(None), True, False),  # build time
        (dhaka(8, 30), state_with(None), True, False),  # the wait didn't get through: send now
        (dhaka(14, 0), delivered_on("2026-10-31"), False, False),
        (dhaka(1, 0), delivered_on("2026-10-31"), False, False),  # already sent (e.g. a manual deliver)
        (dhaka(1, 0), state_with(None, failed=5), False, False),  # failing all day: stop
        (dhaka(1, 0), None, False, True),  # unreadable state: wait anyway, the app decides at 07:15
    ],
)
def test_overnight_decisions(settings, when, state, run, sleep):
    d = decide(state, when, settings, overnight=True)
    assert (d.run, d.sleep) == (run, sleep), d.reason
    if sleep:
        assert d.collect is False  # a waiting job collects when it hands over


def test_overnight_target_window(settings):
    tz = timezone(timedelta(hours=6))
    local = lambda h, m=0, day=31: datetime(2026, 10, day, h, m, tzinfo=tz)  # noqa: E731
    assert overnight_target(local(21, 0, 30), settings) == local(7, 15)
    assert overnight_target(local(23, 59, 30), settings) == local(7, 15)
    assert overnight_target(local(3, 0), settings) == local(7, 15)
    assert overnight_target(local(7, 14), settings) == local(7, 15)
    assert overnight_target(local(7, 15), settings) is None
    assert overnight_target(local(20, 59), settings) is None
    same_day = replace(settings, schedule=replace(settings.schedule, overnight_from="02:00"))
    assert overnight_target(local(1, 59), same_day) is None
    assert overnight_target(local(2, 0), same_day) == local(7, 15)
    assert overnight_target(local(22, 0), same_day) is None
    off = replace(settings, schedule=replace(settings.schedule, overnight_from=""))
    assert overnight_target(local(3, 0), off) is None


def test_sleep_plan_caps_one_job_below_githubs_limit(settings):
    cap = settings.schedule.max_sleep_minutes * 60
    seconds, reason = sleep_plan(dhaka(21, 10, day=30), settings)
    # 10 h 05 min to 07:15 in equal legs of at most the cap.
    legs = math.ceil((10 * 60 + 5) * 60 / cap)
    assert seconds == pytest.approx((10 * 60 + 5) * 60 / legs) and cap / 2 < seconds <= cap
    assert "handing over" in reason and f"1 of {legs}" in reason and "collects the feeds" in reason
    seconds, reason = sleep_plan(dhaka(5, 0), settings)
    assert seconds == (2 * 60 + 15) * 60 and "until the build time (07:15)" in reason
    long_legs = replace(settings, schedule=replace(settings.schedule, max_sleep_minutes=330))
    seconds, reason = sleep_plan(dhaka(3, 0), long_legs)
    assert seconds == (4 * 60 + 15) * 60 and "until the build time (07:15)" in reason
    assert sleep_plan(dhaka(9, 0), settings)[0] == 0
    assert sleep_plan(dhaka(3, 0), settings, overnight=False)[0] == 0


def test_wake_builds_at_the_build_time(settings):
    w = wake(state_with(None), dhaka(7, 15) + timedelta(seconds=5), settings, slept_seconds=4 * 3600)
    assert (w.go, w.handover) == (True, False), w.reason


def test_wake_hands_over_only_after_a_real_wait(settings):
    w = wake(state_with(None), dhaka(2, 40), settings, slept_seconds=330 * 60)
    assert (w.go, w.handover) == (False, True), w.reason
    # A wait that ended early never starts a new run at once (no runaway loop).
    w = wake(state_with(None), dhaka(2, 40), settings, slept_seconds=MIN_SLEEP_BEFORE_HANDOVER - 1)
    assert (w.go, w.handover) == (False, False), w.reason
    # Already sent meanwhile (e.g. a manual deliver): stop.
    w = wake(delivered_on("2026-10-31"), dhaka(2, 40), settings, slept_seconds=330 * 60)
    assert (w.go, w.handover) == (False, False), w.reason
    # Overnight waits switched off meanwhile: no hand-over.
    w = wake(state_with(None), dhaka(2, 40), settings, slept_seconds=330 * 60, overnight=False)
    assert (w.go, w.handover) == (False, False), w.reason


def test_wake_outside_the_window(settings):
    assert wake(delivered_on("2026-10-31"), dhaka(14), settings, 0).go is False
    assert wake(state_with(None), dhaka(14), settings, 0).go is True  # unsent: send now
    assert wake(state_with(None), dhaka(22, 30, day=30), settings, 0).handover is False  # too little sleep


@pytest.mark.parametrize("max_sleep", [60, 150, 330, 340])
@pytest.mark.parametrize("start_minute", range(21 * 60, 31 * 60 + 15, 7))
def test_every_overnight_chain_ends_at_the_build_time(settings, start_minute, max_sleep):
    """Simulate a wait starting at any minute from 21:00 to 07:14: each job
    sleeps its plan, then wakes; hand-overs start the next job (each also
    collects the feeds). The chain must reach the build time in equal legs,
    with no hand-over in the last half-leg before it, and then build."""
    settings = replace(settings, schedule=replace(settings.schedule, max_sleep_minutes=max_sleep))
    cap = max_sleep * 60
    now = dhaka(0, day=30) + timedelta(minutes=start_minute)
    build = dhaka(7, 15, day=31) if now >= dhaka(21, day=30) else dhaka(7, 15, day=30)
    legs = math.ceil((build - now).total_seconds() / cap)
    # The evening's edition went out in the morning (else, before 22:00, it is sent late at once).
    state = state_with({"status": "delivered"}, key="2026-10-30")
    handovers = 0
    for _ in range(legs + 2):
        seconds, _reason = sleep_plan(now, settings)
        assert seconds <= cap
        now += timedelta(seconds=seconds + 5)
        w = wake(state, now, settings, slept_seconds=seconds + 5)
        if w.go:
            break
        assert w.handover, w.reason
        assert seconds + 5 >= MIN_SLEEP_BEFORE_HANDOVER and (build - now).total_seconds() > cap / 2 - 60
        handovers += 1
        now += timedelta(seconds=30)  # the next run starts
    else:
        pytest.fail("the chain never reached the build time")
    assert build <= now <= build + timedelta(minutes=5) and handovers <= max(legs - 1, 0)


def _outputs(path) -> dict:
    return dict(line.split("=", 1) for line in path.read_text().splitlines())


@pytest.mark.parametrize(
    "visibility, switch, sleep",
    [("public", "", "true"), ("private", "", "false"), ("", "", "false"), ("public", "off", "false"), ("private", "on", "true")],
)
def test_check_starts_overnight_waits_only_when_allowed(settings, monkeypatch, tmp_path, visibility, switch, sleep):
    monkeypatch.setenv("BCS_STATE_PATH", str(settings.state_path))
    out = tmp_path / "gh_output"
    monkeypatch.setenv("GITHUB_OUTPUT", str(out))
    monkeypatch.setenv("REPO_VISIBILITY", visibility)
    monkeypatch.setenv("OVERNIGHT_WAIT", switch)
    assert gate_main(["check", "--now", dhaka(1, 0).isoformat()]) == 0
    values = _outputs(out)
    assert values["sleep"] == sleep and values["run"] == "false"


def test_sleep_command_sleeps_and_reports(settings, monkeypatch, tmp_path, capsys):
    monkeypatch.setenv("BCS_STATE_PATH", str(settings.state_path))
    out = tmp_path / "gh_output"
    monkeypatch.setenv("GITHUB_OUTPUT", str(out))
    slept = []
    monkeypatch.setattr(gate, "_sleep", slept.append)
    assert gate_main(["sleep", "--now", dhaka(5, 0).isoformat()]) == 0
    assert slept == [(2 * 60 + 15) * 60 + 5]
    values = _outputs(out)
    assert values["planned"] == str((2 * 60 + 15) * 60) and "slept" in values
    # Outside the window: no sleep at all.
    slept.clear()
    assert gate_main(["sleep", "--now", dhaka(9, 0).isoformat()]) == 0
    assert slept == []
    # The workflow's test mode sleeps a few seconds only.
    assert gate_main(["sleep", "--test"]) == 0
    assert slept == [gate.TEST_SLEEP_SECONDS + 5]


def test_wake_command_outputs(settings, monkeypatch, tmp_path):
    monkeypatch.setenv("BCS_STATE_PATH", str(settings.state_path))
    out = tmp_path / "gh_output"
    monkeypatch.setenv("GITHUB_OUTPUT", str(out))
    assert gate_main(["wake", "--slept", "19800", "--now", dhaka(2, 40).isoformat()]) == 0
    assert _outputs(out) == {"go": "false", "handover": "true"}
    out.unlink()
    assert gate_main(["wake", "--slept", "", "--now", dhaka(2, 40).isoformat()]) == 0  # step output missing
    assert _outputs(out) == {"go": "false", "handover": "false"}
    out.unlink()
    assert gate_main(["wake", "--slept", "300", "--now", dhaka(7, 16).isoformat()]) == 0
    assert _outputs(out) == {"go": "true", "handover": "false"}
    out.unlink()
    assert gate_main(["wake", "--test"]) == 0
    assert _outputs(out) == {"go": "false", "handover": "true"}


def test_heartbeat_sleep_is_chunked(monkeypatch):
    clock = {"t": 0.0}
    naps = []
    monkeypatch.setattr(gate.time, "monotonic", lambda: clock["t"])

    def nap(seconds):
        naps.append(seconds)
        clock["t"] += seconds

    monkeypatch.setattr(gate.time, "sleep", nap)
    gate._sleep(gate.HEARTBEAT_SECONDS * 2.5)
    assert naps == [gate.HEARTBEAT_SECONDS, gate.HEARTBEAT_SECONDS, gate.HEARTBEAT_SECONDS / 2]


@pytest.mark.parametrize(
    "changes, message",
    [
        ({"build_lead_minutes": 70}, "build_lead_minutes"),  # longer than max_wait_minutes
        ({"build_lead_minutes": 2}, "build_lead_minutes"),
        ({"overnight_from": "07:30"}, "overnight_from"),  # between the build time and delivery
        ({"overnight_from": "25:00"}, "overnight_from"),
        ({"max_sleep_minutes": 400}, "max_sleep_minutes"),
        ({"max_sleep_minutes": 45}, "max_sleep_minutes"),  # legs could end before a hand-over is allowed
        ({"max_wait_minutes": 120}, "max_wait_minutes"),
    ],
)
def test_schedule_config_validation(env_vars, tmp_path, changes, message):
    from app.config import ConfigError, load_settings
    import shutil
    import tomllib

    cfg = tmp_path / "config"
    shutil.copytree(load_settings(env=env_vars).config_dir, cfg)
    data = (cfg / "settings.toml").read_text(encoding="utf-8")
    for key, value in changes.items():
        import re

        line = f"{key} = {value!r}".replace("'", '"') if isinstance(value, str) else f"{key} = {value}"
        data = re.sub(rf"(?m)^{key} = .*$", line, data)
    tomllib.loads(data)
    (cfg / "settings.toml").write_text(data, encoding="utf-8")
    with pytest.raises(ConfigError, match=message):
        load_settings(env={**env_vars, "BCS_CONFIG_DIR": str(cfg)})


def test_build_at_the_build_time_waits_in_the_job_until_0800(monkeypatch, tmp_path):
    """After an overnight wait the briefing job starts at ~07:16: it builds,
    then waits the remaining ~44 minutes in the same job and sends at 08:00."""
    clock = {"now": dhaka(7, 16, day=23)}
    slept = []

    def fake_sleep(seconds):
        slept.append(seconds)
        clock["now"] += timedelta(seconds=seconds)

    monkeypatch.setattr(cli, "utcnow", lambda: clock["now"])
    monkeypatch.setattr(cli, "_sleep", fake_sleep)
    tg = FakeTelegram()
    monkeypatch.setattr(cli, "make_telegram", lambda settings: tg)
    monkeypatch.setattr(cli, "make_fetcher", lambda settings: None)
    _offline_env(monkeypatch, tmp_path)
    assert cli.main(["run", "--hold", "--no-pdf"]) == 0
    result = json.loads((tmp_path / "out" / "run-result.json").read_text())
    assert result["outcome"] == "delivered" and tg.sent
    assert len(slept) == 1 and 43 * 60 <= slept[0] <= 44 * 60 + 1
    assert clock["now"] >= dhaka(8, 0, day=23)


def test_an_evening_tick_starts_tomorrows_wait_after_a_given_up_day(settings):
    """Today hit the failure limit (e.g. a bad secret all day, fixed in the
    evening): a tick between 21:00 and 22:00 still starts tonight's wait."""
    state = state_with(None, failed=settings.schedule.max_runs_per_day, key="2026-10-30")
    d = decide(state, dhaka(21, 30, day=30), settings, overnight=True)
    assert d.sleep and not d.run, d.reason
    # Not given up and unsent before 22:00: today's edition is still sent late.
    d = decide(state_with(None, key="2026-10-30"), dhaka(21, 30, day=30), settings, overnight=True)
    assert d.run and not d.sleep, d.reason
