"""Story-selection audit rules: same-event detection, development kinds,
priority gates, tie-break, the weekly topic cap, the lost-before penalty,
per-source screening caps, the analysis queue and the model-merge check."""

import re
import shutil
import tomllib
from dataclasses import replace
from datetime import timedelta

import pytest

from app.collector import FeedItem
from app.config import ConfigError, load_settings
from app.pipeline import Pipeline
from app.scoring import EventMatcher, event_signature, rank_stories
from app.screening import build_recent, validate_screening
from app.sources import load_sources
from app.syllabus import load_syllabus
from app.util import iso

from .conftest import NOW, FakeTelegram

T0 = NOW - timedelta(hours=24)  # when the last delivered edition was built


@pytest.fixture
def profile(settings):
    return load_syllabus(settings.config_dir)


# ------------------------------------------------------------------ helpers
def story(eid, score, topic, *, subject="economy", priority=8, published=None):
    return {"event_id": eid, "score": score, "priority": priority, "published_at": published,
            "analysis": {"syllabus_topic": topic, "categories": [subject]}}


def ids(stories):
    return [s["event_id"] for s in stories]


def screen_item(cid, **kw):
    item = {"id": cid, "decision": "select", "story_type": "policy_decision", "topic": "bd_banking_monetary", "priority": 8,
            "categories": ["economy"], "exam_hook": "h", "rationale": "r"}
    item.update(kw)
    return item


# Background news: makes "bangladesh", "bank", "gaza" and "dhaka" common words.
FILLER = [
    "Bangladesh Bank keeps policy rate unchanged", "Bangladesh Bank tightens loan rescheduling rules",
    "Bangladesh inflation eases in October", "Bangladesh signs trade deal with Japan",
    "Gaza aid convoy reaches Rafah", "Gaza hospitals run short of fuel", "Gaza ceasefire talks resume in Cairo",
    "Gaza truce: hostages exchanged", "Dhaka air quality worst in the world again", "Dhaka metro rail extends hours",
    "Dhaka traffic: new bus route franchise", "Dhaka WASA raises water tariff",
]


def add_event(state, eid, title, *, status="analysed", topic="bd_trade", subject="economy", priority=8.0, score=80.0,
              hook="", analysed_at=NOW, published=NOW - timedelta(hours=3), source="dailystar_bangladesh"):
    aid = f"a_{eid}"
    state["articles"][aid] = {
        "id": aid, "event_id": eid, "source_id": source, "source_name": source, "title": title, "url": f"https://example.com/{eid}",
        "canonical_url": f"https://example.com/{eid}", "excerpt": "x" * 300, "published_at": iso(published),
        "retrieved_at": iso(published), "date_status": "ok",
    }
    ev = {"event_id": eid, "article_ids": [aid], "status": status, "attempts": 0, "created_at": iso(published),
          "screening": {"decision": "select", "priority": priority, "topic": topic, "exam_hook": hook, "development_kind": "",
                        "story_type": "policy_decision", "categories": [subject]}}
    if status in ("analysed", "included"):
        ev["analysed_at"] = iso(analysed_at)
        ev["analysis"] = {"syllabus_topic": topic, "categories": [subject], "score": score, "analysed_article_id": aid,
                          "headline_bn": title, "key_facts": [], "what_happened": ""}
    state["events"][eid] = ev
    return ev


@pytest.fixture
def pipe(make_pipeline, settings):
    p = make_pipeline()
    p.state = p.store.load()
    for i, title in enumerate(FILLER):
        add_event(p.state, f"f{i}", title, status="rejected")
    return p


# ------------------------------------------------------------------ same event
def test_same_event_needs_three_rare_shared_words():
    corpus = [event_signature(t) for t in FILLER]
    a = event_signature("Duterte pleads not guilty at start of ICC trial", "ICC trial of former Philippine president Duterte")
    b = event_signature("ICC opens trial of Philippines' Duterte", "Duterte ICC trial opens in The Hague")
    bn = event_signature("রূপপুর পারমাণবিক বিদ্যুৎকেন্দ্রের প্রথম ইউনিট চালুর অনুমতি", "Rooppur nuclear plant unit-1 operating licence")
    en = event_signature("Rooppur unit-1 gets licence to generate power", "Rooppur nuclear power plant licence")
    m = EventMatcher(corpus + [a, b, bn, en])
    assert m.same(a, b)
    assert m.same(bn, en)  # the English exam hook links a Bengali and an English report
    # False positives the rule must avoid: only common words shared, or a single rare one.
    assert not m.same(event_signature("Bangladesh Bank keeps policy rate unchanged"),
                      event_signature("Bangladesh Bank tightens loan rescheduling rules"))
    assert not m.same(event_signature("Gaza ceasefire holds"), event_signature("Gaza ceasefire collapses"))
    assert not m.same(a, en)
    # Two rare words are not enough (both reports mention "billion" and "november").
    assert not m.same(event_signature("Exports rise nearly 3%", "Exports reach $4.5 billion in November"),
                      event_signature("Remittances hit three-month high in November", "Remittance inflow of $2.9 billion"))


def test_words_in_half_the_events_are_never_rare():
    # The offline sample: every title carries "[SAMPLE]" and two mention Bangladesh.
    tiny = [event_signature(t, "[মক] নমুনা") for t in (
        "[SAMPLE] Cabinet approves draft amendment to Bangladesh Labour Act",
        "[SAMPLE] Bangladesh, Nepal sign hydropower trade MoU",
        "[SAMPLE] Remittance inflow rises in September",
        "উপকূলে ঘূর্ণিঝড় প্রস্তুতি সভা",
    )]
    m = EventMatcher(tiny)
    assert not any(m.same(x, y) for x in tiny for y in tiny if x is not y)


def test_ranking_keeps_a_second_report_of_one_event_out():
    a = story("a", 85, "int_un_system", subject="international_affairs")
    b = story("b", 80, "int_global_issues", subject="international_affairs")  # same event, other topic
    c = story("c", 75, "bd_banking_monetary")
    same = lambda x, y: {x["event_id"], y["event_id"]} == {"a", "b"}  # noqa: E731
    assert ids(rank_stories([a, b, c], 70, 8, 1, 3, same_event=same)) == ["a", "c"]
    assert ids(rank_stories([a, b, c], 70, 8, 1, 3)) == ["a", "b", "c"]


def test_select_sends_one_report_of_an_event(pipe):
    add_event(pipe.state, "icc1", "Duterte pleads not guilty at start of ICC trial", topic="int_un_system",
              subject="international_affairs", score=86, hook="ICC trial of former Philippine president Duterte")
    add_event(pipe.state, "icc2", "ICC opens trial of Philippines' Duterte", topic="int_global_issues",
              subject="international_affairs", score=84, hook="Duterte ICC trial opens in The Hague")
    add_event(pipe.state, "bank", "Bangladesh Bank cuts policy rate", topic="bd_banking_monetary", score=82)
    assert ids(pipe._select(NOW)) == ["icc1", "bank"]


# ------------------------------------------------------------------ development kinds
def test_only_a_new_development_kind_makes_a_repeat_a_follow_up(profile):
    _, rmap = build_recent([{"event_id": "ev_old", "date": "2026-11-28", "headline": "পরিবহন ধর্মঘট", "title": "Strike", "hook": "strike"}])
    dev = "নতুন ঘটনা"
    raw = {"results": [
        screen_item("c1", repeat_of="r1", new_development=dev, development_kind="court_ruling"),
        screen_item("c2", repeat_of="r1", new_development=dev, development_kind="reaction"),
        screen_item("c3", repeat_of="r1", new_development=dev),                                 # kind missing
        screen_item("c4", repeat_of="r1", new_development=dev, development_kind=["decision"]),  # malformed
        screen_item("c5", repeat_of="r1", new_development="", development_kind="decision"),     # nothing named
        screen_item("c6", development_kind="analysis"),                                          # not a repeat
        screen_item("c7", development_kind={"x": 1}),
    ]}
    d = validate_screening(raw, {f"c{i}": f"e{i}" for i in range(1, 8)}, profile, recent_map=rmap).decisions
    assert d["e1"]["decision"] == "select" and d["e1"]["followup_of"]["event_id"] == "ev_old"
    assert d["e2"]["decision"] == "reject" and "(reaction is not a new development)" in d["e2"]["forced_reject"]
    assert d["e3"]["decision"] == "reject" and "(unnamed is not a new development)" in d["e3"]["forced_reject"]
    assert d["e4"]["decision"] == "reject" and d["e4"]["development_kind"] == ""
    assert d["e5"]["decision"] == "reject" and "followup_of" not in d["e5"]
    assert d["e6"]["decision"] == "select" and d["e6"]["development_kind"] == "analysis"
    assert d["e7"]["decision"] == "select" and d["e7"]["development_kind"] == ""


def test_near_identical_headline_is_a_repeat_on_any_topic():
    ev = {"event_id": "new", "screening": {"development_kind": ""},
          "analysis": {"headline_bn": "ঢাকায় মেট্রোরেলের নতুন লাইন চালু", "syllabus_topic": "bd_infrastructure", "key_facts": [], "what_happened": ""}}
    recent = [{"event_id": "old", "date": "2026-11-30", "headline": "ঢাকায় মেট্রোরেলের নতুন লাইন চালু হলো", "topic": "bd_governance", "numbers": set()}]
    assert Pipeline._repeat_of_sent(ev, recent)["event_id"] == "old"
    recent[0]["headline"] = "চট্টগ্রামে নতুন বন্দর টার্মিনাল উদ্বোধন"
    assert Pipeline._repeat_of_sent(ev, recent) is None
    # A follow-up with a real development is exempt, even with a similar headline; a malformed kind is not.
    recent[0]["headline"] = "ঢাকায় মেট্রোরেলের নতুন লাইন চালু হলো"
    ev["screening"] = {"followup_of": {"event_id": "old"}, "development_kind": "official_data"}
    assert Pipeline._repeat_of_sent(ev, recent) is None
    ev["screening"]["development_kind"] = ["official_data"]
    assert Pipeline._repeat_of_sent(ev, recent)["event_id"] == "old"


# ------------------------------------------------------------------ priority gates
def test_screening_priority_gates(profile):
    raw = {"results": [
        screen_item("c1", priority=4),
        screen_item("c2", priority=5),
        screen_item("c3", decision="maybe", priority=6, topic="sci_space"),
        screen_item("c4", decision="maybe", priority=6, topic="env_climate"),
        screen_item("c5", decision="maybe", priority=6),
        screen_item("c6", decision="maybe", priority=5, topic="sci_space"),
    ]}
    d = validate_screening(raw, {f"c{i}": f"e{i}" for i in range(1, 7)}, profile, maybe_min_priority=7).decisions
    assert d["e1"]["decision"] == "reject" and d["e1"]["forced_reject"] == "weak select (priority 4)"
    assert [d[f"e{i}"]["decision"] for i in range(2, 7)] == ["select", "maybe", "maybe", "reject", "reject"]


def test_priority_gate_admits_weak_stories_only_through_a_reserved_slot():
    strong = [story(f"e{i}", 90 - i, f"t{i}") for i in range(3)]
    weak_sci = story("sci", 88, "sci_space", subject="science_technology", priority=6)
    weak_eco = story("eco", 95, "bd_trade", priority=6)
    weak_ict = story("ict", 92, "bd_ict_digital", subject="science_technology", priority=6)
    picked = rank_stories(strong + [weak_sci, weak_eco, weak_ict], 70, 8, 1, 0, ("science_technology",), min_priority_normal=7)
    assert ids(picked) == ["e0", "e1", "e2", "sci"]  # at 88 points, e2's priority 8 ranks first
    assert "sci" not in ids(rank_stories(strong + [weak_sci], 70, 8, 1, 0, (), min_priority_normal=7))
    # Only sci_ topics fill the science slot: a digital-Bangladesh story does not.
    ict = story("ict", 92, "bd_ict_digital", subject="science_technology", priority=7)
    assert ids(rank_stories([ict, weak_sci], 70, 8, 1, 3, ("science_technology",), min_priority_normal=7)) == ["ict", "sci"]


def test_ties_go_to_higher_priority_then_to_the_newer_report():
    old = story("a-old", 80, "t1", published="2026-10-22T01:00:00+00:00")
    new = story("b-new", 80, "t2", published="2026-10-22T09:00:00+00:00")
    urgent = story("c-urgent", 80, "t3", priority=9, published="2026-10-21T09:00:00+00:00")
    undated = story("d-undated", 80, "t4")
    assert ids(rank_stories([old, undated, new, urgent], 70, 8)) == ["c-urgent", "b-new", "a-old", "d-undated"]
    assert ids(rank_stories([old, new], 70, 1)) == ["b-new"]  # with one slot the tie decides


# ------------------------------------------------------------------ weekly topic cap
def test_weekly_topic_cap_with_an_exemption_for_priority_9():
    bank, other = story("bank", 90, "bd_banking_monetary"), story("other", 80, "bd_trade")
    week = {"bd_banking_monetary": 4}
    assert ids(rank_stories([bank, other], 70, 8, 1, 3, week_counts=week, max_per_topic_week=4)) == ["other"]
    assert ids(rank_stories([bank, other], 70, 8, 1, 3, week_counts=week, max_per_topic_week=5)) == ["bank", "other"]
    assert ids(rank_stories([bank, other], 70, 8, 1, 3, week_counts=week, max_per_topic_week=0)) == ["bank", "other"]
    big = story("big", 85, "bd_banking_monetary", priority=9)
    assert ids(rank_stories([bank, big, other], 70, 8, 1, 3, week_counts=week, max_per_topic_week=4)) == ["big", "other"]
    # This edition's stories count too: 3 sent + 1 picked reach the cap.
    bank2 = story("bank2", 88, "bd_banking_monetary")
    assert ids(rank_stories([bank, bank2], 70, 8, 2, 3, week_counts={"bd_banking_monetary": 3}, max_per_topic_week=4)) == ["bank"]


def test_select_counts_the_week_from_sent_stories(pipe):
    for day in range(4):
        add_event(pipe.state, f"s{day}", f"Banking story {day}", status="included", topic="bd_banking_monetary",
                  published=NOW - timedelta(days=day + 1))
        date = (NOW - timedelta(days=day + 1)).date().isoformat()
        pipe.state["editions"][date] = {"date": date, "edition_date": date, "status": "delivered", "story_event_ids": [f"s{day}"],
                                        "created_at": iso(NOW - timedelta(days=day + 1)), "delivered_at": iso(NOW - timedelta(days=day + 1))}
    add_event(pipe.state, "bank", "Bank merger deadline extended", topic="bd_banking_monetary", score=90)
    add_event(pipe.state, "trade", "Exports grow in October", topic="bd_trade", score=80)
    assert ids(pipe._select(NOW)) == ["trade"]
    pipe.state["events"]["bank"]["screening"]["priority"] = 9.0
    assert ids(pipe._select(NOW)) == ["bank", "trade"]


# ------------------------------------------------------------------ lost before
def lost_state(pipe):
    pipe.state["editions"]["2026-10-22"] = {
        "date": "2026-10-22", "edition_date": "2026-10-22", "status": "delivered", "story_event_ids": ["sent"],
        "created_at": iso(T0), "delivered_at": iso(T0 + timedelta(minutes=45)),
    }
    old = NOW - timedelta(hours=26)
    add_event(pipe.state, "sent", "Policy rate raised", status="included", topic="bd_banking_monetary", published=old, analysed_at=T0)
    add_event(pipe.state, "lost_same", "Banks told to cut lending rates", topic="bd_banking_monetary", published=old, analysed_at=T0)
    add_event(pipe.state, "lost_other", "Export earnings data released", topic="bd_trade", published=old, analysed_at=T0 - timedelta(hours=1))
    add_event(pipe.state, "new", "Climate fund approves adaptation projects", topic="env_climate", subject="environment_climate")


def test_a_story_that_lost_in_the_last_edition_must_clearly_win(pipe):
    lost_state(pipe)
    scores = {s["event_id"]: s["score"] for s in pipe._select(NOW)}
    assert scores == {"new": 80.0, "lost_other": 74.0}  # lost_same: same topic as a story it lost to
    assert pipe.state["events"]["lost_other"]["analysis"]["score"] == 80.0  # only the ranking score changes
    # Editions saved before created_at existed: compared with the delivery time.
    del pipe.state["editions"]["2026-10-22"]["created_at"]
    assert {s["event_id"]: s["score"] for s in pipe._select(NOW)} == {"new": 80.0, "lost_other": 74.0}


def test_lost_before_penalty_can_drop_a_story_below_the_floor(pipe):
    lost_state(pipe)
    pipe.state["events"]["lost_other"]["analysis"]["score"] = 74.0
    assert ids(pipe._select(NOW)) == ["new"]
    assert not Pipeline._lost_before(pipe.state["events"]["new"], pipe._last_delivered())
    assert not Pipeline._lost_before(pipe.state["events"]["new"], None)  # nothing delivered yet


# ------------------------------------------------------------------ per-source caps
def test_per_source_cap_keeps_the_newest_single_feed_candidates(pipe, settings):
    pipe.s = replace(settings, screening=replace(settings.screening, max_candidates_per_source={"sciencedaily": 2}))
    events = [add_event(pipe.state, f"sd{i}", f"Lab study {i}", status="new", source="sciencedaily",
                        published=NOW - timedelta(hours=i + 1)) for i in range(4)]
    both = add_event(pipe.state, "both", "Comet seen from Earth", status="new", source="sciencedaily", published=NOW - timedelta(hours=9))
    pipe.state["articles"]["a_both2"] = {**pipe.state["articles"]["a_both"], "id": "a_both2", "source_id": "bbc_science"}
    both["article_ids"].append("a_both2")
    daily = add_event(pipe.state, "daily", "Budget passed", status="new", published=NOW - timedelta(hours=10))
    assert ids(pipe._cap_per_source([*events, both, daily])) == ["sd0", "sd1", "both", "daily"]


def test_screening_applies_the_per_source_cap(make_pipeline, settings):
    from app.llm.mock import ScriptedProvider

    seen = []

    def screening(request):
        seen.extend(c["title"] for c in request.payload["candidates"])
        return {"results": []}

    prov = ScriptedProvider()
    prov.queue(screening)
    p = make_pipeline(provider=prov)
    p.s = replace(settings, screening=replace(settings.screening, max_candidates_per_source={"sciencedaily": 1}))
    p.state = p.store.load()
    for i in range(3):
        add_event(p.state, f"sd{i}", f"Lab study {i}", status="new", source="sciencedaily", published=NOW - timedelta(hours=i + 1))
    p._screen(NOW)
    assert seen == ["Lab study 0"]
    assert p.state["events"]["sd2"]["status"] == "new" and "screening_attempts" not in p.state["events"]["sd2"]


def test_shipped_configuration_values(settings, sources):
    assert settings.edition.min_story_score == 70 and settings.selection.min_priority_normal == 7
    assert settings.selection.max_stories_per_topic_week == 4 and settings.analysis.max_analyses_per_run == 18
    assert settings.selection.reserve_subjects == ("science_technology", "bangladesh_affairs", "environment_climate")
    assert settings.screening.max_candidates_per_source == {"sciencedaily": 8, "bbc_science": 8}
    enabled = {s.id: s.enabled for s in sources}
    assert enabled["nasa_news"] is False and enabled["bbc_technology"] is False


@pytest.mark.parametrize("title,dropped", [
    ("World News in Brief: Sudan aid, Gaza update", True),
    ("APOD: The Horsehead Nebula", True),
    ("Watch: how a volcano erupts", True),
    ("Thanksgiving travel hits a record", True),
    ("What's Up: December skywatching tips", True),
    ("What’s Up: December skywatching tips", True),
    ("UN report: world hunger rises again", False),
])
def test_new_title_filters(make_pipeline, title, dropped):
    item = FeedItem(id="x", source_id="un_news_all", source_name="UN", title=title, url="https://news.un.org/en/story/2026/12/1",
                    canonical_url="https://news.un.org/en/story/2026/12/1", excerpt="", published_at=None, retrieved_at="",
                    date_status="missing", language="en")
    assert make_pipeline()._excluded(item) is dropped


@pytest.mark.parametrize("key,value,message", [
    ("min_priority_normal", "11", "min_priority_normal"),
    ("min_priority_normal", '"7"', "min_priority_normal"),
    ("max_stories_per_topic_week", "-1", "max_stories_per_topic_week"),
    ("max_stories_per_topic_week", "2.5", "max_stories_per_topic_week"),
    ("max_candidates_per_source", "{ sciencedaily = 0 }", "max_candidates_per_source"),
    ("max_candidates_per_source", '["sciencedaily"]', "max_candidates_per_source"),
])
def test_new_settings_are_validated(env_vars, tmp_path, key, value, message):
    cfg = tmp_path / "config"
    shutil.copytree(load_settings(env=env_vars).config_dir, cfg)
    data = re.sub(rf"(?m)^{key} = .*$", f"{key} = {value}", (cfg / "settings.toml").read_text(encoding="utf-8"))
    tomllib.loads(data)
    (cfg / "settings.toml").write_text(data, encoding="utf-8")
    with pytest.raises(ConfigError, match=message):
        load_settings(env={**env_vars, "BCS_CONFIG_DIR": str(cfg)})


# ------------------------------------------------------------------ analysis queue
def test_analysis_queue_skips_second_reports_and_recent_events(pipe):
    add_event(pipe.state, "p1", "Duterte pleads not guilty at start of ICC trial", status="selected", priority=8,
              hook="ICC trial of former Philippine president Duterte")
    add_event(pipe.state, "p2", "ICC opens trial of Philippines' Duterte", status="selected", priority=7,
              hook="Duterte ICC trial opens in The Hague")
    add_event(pipe.state, "done", "Rooppur unit-1 gets licence to generate power", analysed_at=NOW - timedelta(hours=10),
              hook="Rooppur nuclear power plant licence")
    add_event(pipe.state, "p3", "রূপপুর পারমাণবিক বিদ্যুৎকেন্দ্রের প্রথম ইউনিট চালুর অনুমতি", status="maybe", priority=9,
              hook="Rooppur nuclear plant unit-1 operating licence")
    add_event(pipe.state, "p4", "Bangladesh Bank cuts policy rate", status="maybe", priority=7)
    assert ids(pipe._pending_analysis(NOW)) == ["p1", "p4"]
    # A follow-up screening accepted (a real development) is analysed; a reaction is not.
    p3 = pipe.state["events"]["p3"]["screening"]
    p3.update(followup_of={"event_id": "done"}, development_kind="reaction")
    assert ids(pipe._pending_analysis(NOW)) == ["p1", "p4"]
    p3["development_kind"] = "decision"
    assert ids(pipe._pending_analysis(NOW)) == ["p3", "p1", "p4"]
    # Another screening topic: not taken for a second report of the same event.
    del p3["followup_of"]
    p3["topic"] = "bd_infrastructure"
    assert ids(pipe._pending_analysis(NOW)) == ["p3", "p1", "p4"]
    p3["topic"] = "bd_trade"
    # Analysed more than 48 hours ago: no longer blocks a new report.
    pipe.state["events"]["done"]["analysed_at"] = iso(NOW - timedelta(hours=49))
    assert ids(pipe._pending_analysis(NOW)) == ["p3", "p1", "p4"]


def test_analysis_queue_order_and_reserved_calls(pipe, settings):
    pipe.s = replace(settings, analysis=replace(settings.analysis, max_analyses_per_run=3))
    add_event(pipe.state, "a", "Parliament passes data protection law", status="selected", priority=9)
    add_event(pipe.state, "b-maybe", "Port tariff revised", status="maybe", priority=8, published=NOW - timedelta(hours=1))
    add_event(pipe.state, "b-select", "New pay scale announced", status="selected", priority=8, published=NOW - timedelta(hours=5))
    add_event(pipe.state, "c", "Rice import duty cut", status="selected", priority=7)
    add_event(pipe.state, "sci", "Webb telescope spots early galaxy", status="maybe", priority=5, topic="sci_space")
    add_event(pipe.state, "env", "Sundarbans tiger count rises", status="maybe", priority=4, topic="env_pollution_conservation")
    # Ties: "select" before "maybe"; one call is kept for the science item, none for a priority-4 one.
    assert ids(pipe._pending_analysis(NOW)) == ["a", "b-select", "sci", "b-maybe", "c", "env"]
    pipe.state["events"]["env"]["screening"]["priority"] = 5.0
    assert ids(pipe._pending_analysis(NOW)) == ["a", "sci", "env", "b-select", "b-maybe", "c"]
    # A family already inside the budget needs nothing kept.
    pipe.state["events"]["sci"]["screening"]["priority"] = 9.5
    pipe.state["events"]["env"]["screening"]["priority"] = 9.4
    assert ids(pipe._pending_analysis(NOW))[:3] == ["sci", "env", "a"]


# ------------------------------------------------------------------ model merges
def test_model_merges_need_a_shared_topic_or_a_rare_title_word(pipe):
    add_event(pipe.state, "stay", "High Court stays verdict on ship recycling yard", status="new")
    add_event(pipe.state, "waste", "UK report finds toxic waste in imported goods", status="new")
    add_event(pipe.state, "icc1", "Duterte pleads not guilty at ICC", status="new")
    add_event(pipe.state, "icc2", "Philippines: Duterte trial opens", status="new")
    add_event(pipe.state, "gaza1", "Gaza aid trucks stopped", status="new")
    add_event(pipe.state, "gaza2", "Gaza schools reopen", status="new")
    decided = {
        eid: {"decision": "select", "priority": 8.0, "categories": ["international_affairs"], "topic": topic}
        for eid, topic in [("stay", "bd_law_justice"), ("waste", "env_pollution_conservation"), ("icc1", "int_un_system"),
                           ("icc2", "int_leadership_elections"), ("gaza1", "int_conflicts"), ("gaza2", "int_conflicts")]
    }
    pipe._apply_merges([("stay", "waste"), ("icc1", "icc2"), ("gaza1", "gaza2")], decided)
    events = pipe.state["events"]
    assert "stay" in events and "waste" in events  # different topics, nothing rare in common
    assert ("icc1" in events) != ("icc2" in events)  # "duterte" is rare: merged
    assert ("gaza1" in events) != ("gaza2" in events)  # same topic: merged


# ------------------------------------------------------------------ thin day
def test_a_thin_healthy_day_is_delivered_normally(make_pipeline, settings):
    # Fewer stories than edition.min_target_stories pass: a normal edition, no padding, no partial notice.
    tg = FakeTelegram()
    result = make_pipeline(telegram=tg).run(now=NOW)
    assert 0 < result.stories < settings.edition.min_target_stories
    assert result.outcome == "delivered" and not result.partial
    assert tg.sent and not any("আংশিক সংস্করণ" in m for m in tg.sent)
