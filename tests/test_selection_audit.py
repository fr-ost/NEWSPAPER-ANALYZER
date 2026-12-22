"""Story-selection audit rules: same-event detection, development kinds,
priority gates, tie-break, the weekly topic cap, the lost-before penalty,
per-source screening caps, the analysis queue and the model-merge check."""

import logging
import re
import shutil
import tomllib
from dataclasses import replace
from datetime import timedelta

import pytest

from app.collector import FeedItem
from app.config import ConfigError, load_settings
from app.pipeline import MAX_RECENT, Pipeline
from app.prompts import RECENT_RULES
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


def strict(pipe):
    """No thin-day top-up (edition.min_target_stories 0): for tests of the normal caps."""
    pipe.s = replace(pipe.s, edition=replace(pipe.s.edition, min_target_stories=0))
    return pipe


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


def test_a_project_milestone_is_a_new_development(profile, caplog):
    # Rooppur's second grid test after its first grid supply (11-18) had no fitting kind and was rejected as a repeat.
    _, rmap = build_recent([{"event_id": "ev_grid", "date": "2026-11-18", "headline": "রূপপুরের প্রথম ইউনিট জাতীয় গ্রিডে বিদ্যুৎ দিল",
                             "title": "Rooppur unit-1 supplies power to the grid", "hook": "Rooppur unit-1 grid supply"}])
    dev = "Rooppur Unit-1 began a second grid connection test."
    raw = {"results": [
        screen_item("c1", topic="bd_energy_power", repeat_of="r1", new_development=dev, development_kind="milestone"),
        screen_item("c2", topic="bd_energy_power", repeat_of="r1", new_development=dev, development_kind="testing"),  # off the list
        screen_item("c3", topic="bd_energy_power", repeat_of="r1", new_development=dev, development_kind="reaction", priority=7),
    ]}
    with caplog.at_level(logging.INFO, logger="app.screening"):
        d = validate_screening(raw, {"c1": "e1", "c2": "e2", "c3": "e3"}, profile, recent_map=rmap).decisions
    assert d["e1"]["decision"] == "select" and d["e1"]["followup_of"]["event_id"] == "ev_grid"
    assert d["e2"]["decision"] == "reject" and d["e3"]["decision"] == "reject"
    # A forced repeat of priority 8 or more is logged, so a mislabelled kind shows in the run log.
    logged = [r.getMessage() for r in caplog.records if "as a repeat of" in r.getMessage()]
    assert len(logged) == 1 and "priority-8" in logged[0] and "(unnamed is not a new development)" in logged[0] and dev in logged[0]
    assert "milestone (a project or mission reaches a new stage" in RECENT_RULES
    # The selection-time repeat check accepts the follow-up too.
    ev = {"event_id": "new", "screening": {"followup_of": {"event_id": "ev_grid"}, "development_kind": "milestone"},
          "analysis": {"headline_bn": "রূপপুরের প্রথম ইউনিট জাতীয় গ্রিডে বিদ্যুৎ দিল", "syllabus_topic": "bd_energy_power",
                       "key_facts": [], "what_happened": ""}}
    recent = [{"event_id": "ev_grid", "date": "2026-11-18", "headline": "রূপপুরের প্রথম ইউনিট জাতীয় গ্রিডে বিদ্যুৎ দিল",
               "topic": "bd_energy_power", "numbers": set()}]
    assert Pipeline._repeat_of_sent(ev, recent) is None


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
    strict(pipe)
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


def send(pipe, eid, days_ago, topic="bd_banking_monetary"):
    """A story delivered in the edition of ``days_ago`` days before NOW."""
    when = NOW - timedelta(days=days_ago)
    add_event(pipe.state, eid, f"Sent story {eid}", status="included", topic=topic, published=when, analysed_at=when)
    day = when.date().isoformat()
    edition = pipe.state["editions"].setdefault(day, {"date": day, "edition_date": day, "status": "delivered", "story_event_ids": [],
                                                     "created_at": iso(when), "delivered_at": iso(when)})
    edition["story_event_ids"].append(eid)


def test_weekly_cap_counts_seven_days_this_edition_included(pipe):
    strict(pipe)
    for i, days in enumerate((7, 5, 3, 1)):
        send(pipe, f"b{i}", days)
    add_event(pipe.state, "bank", "Bank merger deadline extended", topic="bd_banking_monetary", score=90)
    add_event(pipe.state, "trade", "Exports grow in October", topic="bd_trade", score=80)
    assert ids(pipe._select(NOW)) == ["bank", "trade"]
    assert pipe._week_topic_counts(NOW)["bd_banking_monetary"] == 3  # the edition 7 days back is outside the week
    send(pipe, "b4", 6)
    assert ids(pipe._select(NOW)) == ["trade"]


def test_weekly_cap_counts_every_story_of_the_week(pipe):
    # More than MAX_RECENT stories in the week: the oldest edition's still count.
    strict(pipe)
    for i in range(4):
        send(pipe, f"b{i}", 6)
    for i in range(MAX_RECENT):
        send(pipe, f"o{i}", 1 + i % 5, topic=f"t{i}")
    add_event(pipe.state, "bank", "Bank merger deadline extended", topic="bd_banking_monetary", score=90)
    assert "bank" not in ids(pipe._select(NOW))
    assert len(pipe._recent_sent(NOW)) == MAX_RECENT and pipe._week_topic_counts(NOW)["bd_banking_monetary"] == 4


# ------------------------------------------------------------------ lost before
def lost_state(pipe):
    pipe.state["editions"]["2026-10-22"] = {
        "date": "2026-10-22", "edition_date": "2026-10-22", "status": "delivered", "story_event_ids": ["sent_bn", "sent_bank"],
        "created_at": iso(T0), "delivered_at": iso(T0 + timedelta(minutes=45)),
    }
    old = NOW - timedelta(hours=26)
    add_event(pipe.state, "sent_bn", "রূপপুর পারমাণবিক বিদ্যুৎকেন্দ্রের প্রথম ইউনিট চালুর অনুমতি", status="included", topic="bd_energy_power",
              hook="Rooppur nuclear plant unit-1 operating licence", published=old, analysed_at=T0)
    add_event(pipe.state, "sent_bank", "Policy rate raised", status="included", topic="bd_banking_monetary", published=old, analysed_at=T0)
    # The English report of the licence, held out of that edition as a second report; it is on another topic and
    # would otherwise fill the reserved science slot.
    add_event(pipe.state, "lost_twin", "Rooppur unit-1 gets licence to generate power", topic="sci_discovery", subject="science_technology",
              hook="Rooppur nuclear power plant licence", published=old, analysed_at=T0)
    # A different banking decision that lost the topic's one slot ("Big changes coming to bank boards", 11-22).
    add_event(pipe.state, "lost_same_topic", "Banks told to cut lending rates", topic="bd_banking_monetary", published=old, analysed_at=T0)
    add_event(pipe.state, "lost_other", "Export earnings data released", topic="bd_trade", published=old, analysed_at=T0 - timedelta(hours=1))
    add_event(pipe.state, "new", "Climate fund approves adaptation projects", topic="env_climate", subject="environment_climate")


def test_a_story_that_lost_in_the_last_edition_must_clearly_win(pipe):
    lost_state(pipe)
    expected = {"new": 80.0, "lost_same_topic": 74.0, "lost_other": 74.0}  # lost_twin: the same event as a story sent there
    assert {s["event_id"]: s["score"] for s in pipe._select(NOW)} == expected
    assert pipe.state["events"]["lost_other"]["analysis"]["score"] == 80.0  # only the ranking score changes
    # Editions saved before created_at existed: compared with the delivery time.
    del pipe.state["editions"]["2026-10-22"]["created_at"]
    assert {s["event_id"]: s["score"] for s in pipe._select(NOW)} == expected


def test_lost_before_penalty_can_drop_a_story_below_the_floor(pipe):
    lost_state(pipe)
    pipe.state["events"]["lost_other"]["analysis"]["score"] = 74.0
    assert ids(pipe._select(NOW)) == ["new", "lost_same_topic"]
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
    assert settings.edition.min_target_stories == 5 and settings.selection.topup_min_priority == 6
    assert settings.analysis.topup_max_analyses == 10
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
    ("topup_min_priority", "8", "topup_min_priority"),
    ("topup_min_priority", "-1", "topup_min_priority"),
    ("topup_max_analyses", "-2", "topup_max_analyses"),
    ("topup_max_analyses", "2.5", "topup_max_analyses"),
    ("min_target_stories", "9", "min_target_stories"),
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
TRAIN = ("মেট্রোরেলের পর নারায়ণগঞ্জ-জয়দেবপুরে বৈদ্যুতিক ট্রেনের প্রকল্প, পরে চট্টগ্রাম পর্যন্ত",
         "Bangladesh is planning electric trains for the railway system, starting with the Narayanganj-Joydebpur route.")
METRO = ("গাবতলী–নারায়ণগঞ্জ নতুন মেট্রোরেলে খরচ ৬১ হাজার কোটি টাকা, ঋণদাতা খুঁজছে সরকার",
         "The government is planning a new metro rail project from Gabtoli to Narayanganj costing Tk 61,000 crore and seeking a lender.")


def test_analysis_queue_skips_a_recent_event_only_on_title_evidence(pipe):
    # Analysed or sent in the last 48 hours.
    add_event(pipe.state, "icc_done", "Duterte pleads not guilty at start of ICC trial", topic="int_un_system",
              hook="ICC trial of former Philippine president Duterte", analysed_at=NOW - timedelta(hours=10))
    add_event(pipe.state, "train", TRAIN[0], status="included", topic="bd_infrastructure", hook=TRAIN[1], analysed_at=NOW - timedelta(hours=26))
    add_event(pipe.state, "malaysia", "Malaysia set to repatriate thousands more Myanmar migrants: PM", topic="fp_rohingya",
              analysed_at=NOW - timedelta(hours=20), hook="Malaysia says it will repatriate thousands more Myanmar migrants "
              "after the ICJ ruled Myanmar committed genocide against the Rohingya.")
    # Waiting for analysis.
    add_event(pipe.state, "icc_new", "ICC opens trial of Philippines' Duterte", status="selected", priority=9, topic="int_un_system",
              hook="Duterte ICC trial opens in The Hague")
    add_event(pipe.state, "metro", METRO[0], status="selected", priority=8, topic="bd_infrastructure", hook=METRO[1])
    add_event(pipe.state, "comply", "Myanmar won't comply with ICJ genocide orders", status="selected", priority=7, topic="fp_rohingya",
              hook="Myanmar said it will not comply with all measures ordered by the ICJ in the Rohingya genocide case.")
    # The Duterte trial's titles share its rare words: a second report, skipped.
    assert ids(pipe._pending_analysis(NOW)) == ["metro", "comply"]
    # Hook words alone tie the other two to different events (another rail project, Malaysia's migrant returns):
    # the same-event test the ranking uses would have skipped them, and a skipped story can never be sent.
    events, matcher = pipe.state["events"], pipe._event_matcher()
    for new, done in (("metro", "train"), ("comply", "malaysia")):
        assert matcher.same(pipe._event_signature(events[new]), pipe._event_signature(events[done]))


def test_analysis_queue_analyses_both_reports_of_one_run_and_real_follow_ups(pipe):
    # Two reports waiting together are both analysed: the queue order cannot tell the UN Security Council meeting
    # from 14 countries' statement, the ranking keeps the better-scored one.
    ruling = "the ICJ ruling that Myanmar committed genocide against the Rohingya"
    add_event(pipe.state, "unsc", "Rohingya genocide: UNSC meets today to discuss ICJ ruling", status="selected", topic="int_un_system",
              hook=f"The UN Security Council will meet to discuss {ruling}.")
    add_event(pipe.state, "c14", "14 countries 'acknowledge' ICJ ruling on Rohingya 'genocide'", status="selected", topic="int_un_system",
              hook=f"Fourteen countries acknowledged {ruling}.")
    assert ids(pipe._pending_analysis(NOW)) == ["c14", "unsc"]
    add_event(pipe.state, "done", "Rooppur unit-1 gets licence to generate power", topic="bd_energy_power", analysed_at=NOW - timedelta(hours=10),
              hook="Rooppur nuclear power plant licence")
    add_event(pipe.state, "again", "Rooppur unit-1 licence: plant to generate power", status="maybe", priority=9, topic="bd_energy_power",
              hook="Rooppur nuclear power plant licence issued")
    # A Bengali report shares no title word with the English one, so it costs a call (the ranking keeps one of
    # the two when both compete; screening's "Recently sent" block is the check once one was sent).
    add_event(pipe.state, "bn", "রূপপুর পারমাণবিক বিদ্যুৎকেন্দ্রের প্রথম ইউনিট চালুর অনুমতি", status="selected", priority=7,
              topic="bd_energy_power", hook="Rooppur nuclear plant unit-1 operating licence")
    assert ids(pipe._pending_analysis(NOW)) == ["c14", "unsc", "bn"]
    # A follow-up screening accepted (a real development) is analysed; a reaction is not.
    again = pipe.state["events"]["again"]["screening"]
    again.update(followup_of={"event_id": "done"}, development_kind="reaction")
    assert "again" not in ids(pipe._pending_analysis(NOW))
    again["development_kind"] = "milestone"
    assert ids(pipe._pending_analysis(NOW))[0] == "again"
    # Another screening topic: not taken for a second report of the same event.
    del again["followup_of"]
    again["topic"] = "sci_discovery"
    assert ids(pipe._pending_analysis(NOW))[0] == "again"
    again["topic"] = "bd_energy_power"
    assert "again" not in ids(pipe._pending_analysis(NOW))
    # Analysed more than 48 hours ago: no longer blocks a new report.
    pipe.state["events"]["done"]["analysed_at"] = iso(NOW - timedelta(hours=49))
    assert ids(pipe._pending_analysis(NOW))[0] == "again"


def test_analysis_queue_spends_no_call_on_a_story_the_ranking_cannot_pick(pipe, settings):
    # Below selection.min_priority_normal (7) a story can only take a reserved subject's slot.
    for eid, topic, priority in [("eco6", "bd_banking_monetary", 6), ("eco7", "bd_banking_monetary", 7), ("infra6", "bd_infrastructure", 6),
                                 ("sci6", "sci_space", 6), ("ict6", "bd_ict_digital", 6), ("env6", "env_climate", 6)]:
        add_event(pipe.state, eid, f"Pending story {eid}", status="selected", priority=priority, topic=topic)
    assert ids(pipe._pending_analysis(NOW)) == ["eco7", "env6", "infra6", "sci6"]
    assert pipe._unprocessed_count(NOW) == 4
    pipe.s = replace(settings, selection=replace(settings.selection, reserve_subjects=("science_technology",)))
    assert ids(pipe._pending_analysis(NOW)) == ["eco7", "sci6"]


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


def test_a_cross_language_model_merge_can_rest_on_the_exam_hooks(pipe):
    # A Bengali and an English report share no title word and were screened on different topics.
    add_event(pipe.state, "bn", "নির্বাহী ম্যাজিস্ট্রেটদের বাড়তি ক্ষমতা দেওয়ার প্রজ্ঞাপন", status="new")
    add_event(pipe.state, "en", "HC stays govt order empowering executive magistrates", status="new")
    add_event(pipe.state, "stay", "High Court stays verdict on ship recycling yard", status="new")
    add_event(pipe.state, "waste", "UK report finds toxic waste in imported goods", status="new")
    decided = {
        eid: {"decision": "select", "priority": 8.0, "categories": ["constitution_governance"], "topic": topic, "exam_hook": hook}
        for eid, topic, hook in [
            ("bn", "bd_admin_reform", "A government notification gave executive magistrates arrest and cognisance powers."),
            ("en", "bd_judiciary", "The High Court stayed the government order giving executive magistrates arrest and cognisance powers."),
            ("stay", "bd_judiciary", "The High Court stayed a verdict on a ship recycling yard."),
            ("waste", "env_pollution_conservation", "A UK documentary found toxic waste in imported goods."),
        ]
    }
    pipe._apply_merges([("bn", "en"), ("stay", "waste")], decided)
    events = pipe.state["events"]
    assert ("bn" in events) != ("en" in events)  # the English hooks name the same magistrates' powers
    assert "stay" in events and "waste" in events


# ------------------------------------------------------------------ thin day
def test_a_thin_healthy_day_is_delivered_normally(make_pipeline, settings):
    # Fewer stories than edition.min_target_stories pass: a normal edition, no padding, no partial notice.
    tg = FakeTelegram()
    result = make_pipeline(telegram=tg).run(now=NOW)
    assert 0 < result.stories < settings.edition.min_target_stories
    assert result.outcome == "delivered" and not result.partial
    assert tg.sent and not any("আংশিক সংস্করণ" in m for m in tg.sent)


# ------------------------------------------------------------------ thin-day top-up
def test_topup_fills_a_thin_edition_from_priority_6_above_the_score_floor():
    strong, p6 = story("strong", 85, "bd_trade"), story("p6", 78, "bd_banking_monetary", priority=6)
    weak6, p5 = story("weak6", 69, "bd_budget_fiscal", priority=6), story("p5", 90, "bd_energy_power", priority=5)
    picked = rank_stories([strong, p6, weak6, p5], 70, 8, 1, 3, min_priority_normal=7, min_count=5, topup_min_priority=6)
    assert ids(picked) == ["strong", "p6"]  # never under min_score, never under topup_min_priority
    assert picked[1]["topup"] and "topup" not in picked[0]
    # No top-up without topup_min_priority, or once min_count stories pass.
    for s in (strong, p6):
        s.pop("topup", None)
    assert ids(rank_stories([strong, p6], 70, 8, 1, 3, min_priority_normal=7, min_count=5)) == ["strong"]
    assert ids(rank_stories([strong, p6], 70, 8, 1, 3, min_priority_normal=7, min_count=1, topup_min_priority=6)) == ["strong"]


def test_topup_takes_one_more_story_per_topic_and_two_more_in_the_week():
    rail = [story(f"rail{i}", 90 - i, "bd_infrastructure") for i in range(3)]
    assert ids(rank_stories(rail, 70, 8, 1, 3, min_count=5, topup_min_priority=6)) == ["rail0", "rail1"]  # two per topic, not three
    fund = story("fund", 78, "int_treaties_summits", subject="international_affairs", priority=7)
    week = {"int_treaties_summits": 4}
    assert ids(rank_stories([fund], 70, 8, 1, 3, week_counts=week, max_per_topic_week=4)) == []
    assert ids(rank_stories([fund], 70, 8, 1, 3, week_counts=week, max_per_topic_week=4, min_count=5, topup_min_priority=6)) == ["fund"]
    six = {"int_treaties_summits": 6}
    assert ids(rank_stories([fund], 70, 8, 1, 3, week_counts=six, max_per_topic_week=4, min_count=5, topup_min_priority=6)) == []
    # The subject cap and the same-event test still hold.
    eco = [story(f"e{i}", 90 - i, f"topic{i}") for i in range(5)]
    assert len(rank_stories(eco, 70, 8, 1, 3, min_count=5, topup_min_priority=6)) == 3
    twins = [story("ta", 90, "t1"), story("tb", 85, "t2", priority=6)]
    same = lambda a, b: {a["event_id"], b["event_id"]} == {"ta", "tb"}
    assert ids(rank_stories(twins, 70, 8, 1, 3, same_event=same, min_count=5, topup_min_priority=6)) == ["ta"]


def test_select_tops_up_a_thin_edition(pipe):
    for day in range(1, 5):
        send(pipe, f"b{day}", day)  # four banking stories this week: the cap
    add_event(pipe.state, "bank", "Bank merger deadline extended", topic="bd_banking_monetary", score=90)
    add_event(pipe.state, "trade", "Exports grow in October", topic="bd_trade", score=80)
    add_event(pipe.state, "chile", "Chile seeks free trade agreement", topic="fp_bilateral", subject="foreign_policy_geopolitics",
              priority=6.0, score=76)
    add_event(pipe.state, "fees", "Savings certificate fee introduced", topic="bd_budget_fiscal", priority=5.0, score=74)
    picked = pipe._select(NOW)
    assert ids(picked) == ["bank", "trade", "chile"]
    assert [bool(s.get("topup")) for s in picked] == [True, False, True]
    assert ids(strict(pipe)._select(NOW)) == ["trade"]


def test_a_thin_day_analyses_priority_6_candidates(pipe, settings):
    add_event(pipe.state, "p8", "Parliament passes data protection law", status="selected", priority=8)
    for i in range(6):
        add_event(pipe.state, f"p6_{i}", f"Pending priority-6 story {i}", status="selected", priority=6, topic="bd_banking_monetary")
    add_event(pipe.state, "p5", "Pending priority-5 story", status="selected", priority=5, topic="bd_banking_monetary")
    events = pipe.state["events"]
    pipe._analyse(NOW)
    assert pipe.analyses_done == 1 and events["p8"]["attempts"] == 1  # priority 6 waits for a thin day
    assert pipe._topup_analyses(NOW, have=4) == 3  # three calls per missing story
    assert pipe._topup_analyses(NOW, have=4) == 3  # never the same story twice in a run
    assert sum(events[f"p6_{i}"]["attempts"] for i in range(6)) == 6 and events["p5"]["attempts"] == 0
    assert events["p8"]["attempts"] == 1


def test_topup_analyses_stay_within_the_budgets(pipe, settings):
    for i in range(12):
        add_event(pipe.state, f"p6_{i}", f"Pending priority-6 story {i}", status="selected", priority=6, topic="bd_banking_monetary")
    assert pipe._topup_analyses(NOW, have=0) == 10  # analysis.topup_max_analyses, not 3 x 5
    pipe.s = replace(settings, analysis=replace(settings.analysis, max_analyses_per_run=11))
    assert pipe._topup_analyses(NOW, have=0) == 1  # the run's budget: 11 in all
    pipe.llm_stop_reason = "quota"
    pipe.s = settings
    assert pipe._topup_analyses(NOW, have=0) == 0


def test_only_the_daily_edition_is_topped_up(make_pipeline, settings, monkeypatch):
    import app.pipeline as pipeline_mod

    floors, topups, runs = [], [], []
    real = pipeline_mod.rank_stories
    monkeypatch.setattr(pipeline_mod, "rank_stories", lambda *a, **kw: floors.append(kw["min_count"]) or real(*a, **kw))
    for manual in (True, False):  # a manual (live) run first, then the day's edition
        pipe = make_pipeline(telegram=FakeTelegram())
        monkeypatch.setattr(pipe, "_topup_analyses", lambda now, have, manual=manual: topups.append(manual) or 0)
        runs.append(pipe.run(now=NOW, manual=manual))
    assert runs[0].outcome == "delivered" and 0 < runs[0].stories < settings.edition.min_target_stories  # thin, left as it is
    assert floors == [0, settings.edition.min_target_stories] and topups == [False]


def test_an_analysis_stands_in_only_for_a_report_that_could_take_no_better_slot(pipe):
    # A thin day's top-up analysed a priority-6 report. A priority-8 report of the
    # same event could take a normal slot, which the first never can: it gets its call.
    add_event(pipe.state, "icc_p6", "Duterte pleads not guilty at start of ICC trial", topic="int_un_system", priority=6.0,
              hook="ICC trial of former Philippine president Duterte", analysed_at=NOW - timedelta(hours=10))
    add_event(pipe.state, "icc_new", "ICC opens trial of Philippines' Duterte", status="selected", priority=8, topic="int_un_system",
              hook="Duterte ICC trial opens in The Hague")
    events = pipe.state["events"]
    assert ids(pipe._pending_analysis(NOW)) == ["icc_new"]
    # Analysed at a normal priority, it stands in whatever the new report's priority.
    events["icc_p6"]["screening"]["priority"] = 7.0
    assert ids(pipe._pending_analysis(NOW)) == []
    # A new report that could only take a top-up slot as well is skipped.
    events["icc_p6"]["screening"]["priority"] = 6.0
    events["icc_new"]["screening"]["priority"] = 6.0
    assert ids(pipe._pending_analysis(NOW, topup=True)) == []
    # Once sent, it stands in for any report.
    events["icc_new"]["screening"]["priority"] = 9.0
    day = (NOW - timedelta(hours=10)).date().isoformat()
    pipe.state["editions"][day] = {"date": day, "edition_date": day, "status": "delivered", "story_event_ids": ["icc_p6"],
                                   "created_at": iso(NOW - timedelta(hours=11)), "delivered_at": iso(NOW - timedelta(hours=10))}
    assert ids(pipe._pending_analysis(NOW)) == []


# Prothom Alo's and the Daily Star's reports of one Bangladesh Bank order
# (2026-12-21): titles and exam hooks share no rare word, the Bengali notes
# written from them do. The preview of 2026-12-22 took both as top-up picks.
KYC_BN = {
    "title": "গ্রাহকের সম্পূর্ণ পরিচয় না দেওয়া হিসাবের লেনদেন বন্ধের নির্দেশ",
    "hook": "Banks were told to stop transactions in accounts without complete customer identity information.",
    "headline_bn": "অসম্পূর্ণ কেওয়াইসি-সংবলিত সব হিসাবের লেনদেন স্থগিতের নির্দেশ দিল বাংলাদেশ ব্যাংক",
    "what_happened": "বাংলাদেশ ব্যাংক অসম্পূর্ণ ও অযাচাইকৃত কেওয়াইসি-সংবলিত সব হিসাবের লেনদেন অবিলম্বে স্থগিতের নির্দেশ দিয়েছে। "
                     "নির্দেশনায় ই-কেওয়াইসি, জাতীয় পরিচয়পত্র যাচাই ও বায়োমেট্রিক শনাক্তকরণের বাধ্যবাধকতা উল্লেখ করা হয়েছে।",
    "facts": ["গ্রাহকের হিসাব খোলার সময় ই-কেওয়াইসি সম্পন্ন করা বাধ্যতামূলক।",
              "সাইবার হামলার আশঙ্কায় দেশের একাধিক ব্যাংক অনলাইনভিত্তিক লেনদেন বন্ধ বা সীমিত করেছে।"],
}
KYC_EN = {
    "title": "Bangladesh Bank orders to freeze unverified accounts amid cyber threat",
    "hook": "Bangladesh Bank ordered freezing of unverified accounts across banks and financial service providers amid cyber threats.",
    "headline_bn": "অবৈধ বা অসম্পূর্ণ হিসাব স্থগিতের নির্দেশ দিল বাংলাদেশ ব্যাংক",
    "what_happened": "বাংলাদেশ ব্যাংক আর্থিক প্রতিষ্ঠানগুলোকে অসম্পূর্ণ বা যাচাই না করা গ্রাহক তথ্যযুক্ত হিসাবে লেনদেন অবিলম্বে স্থগিত করতে বলেছে।",
    "facts": ["e-KYC নির্দেশনায় হিসাব খোলার সময় জাতীয় পরিচয়পত্র ও বায়োমেট্রিক যাচাইয়ের কথা বলা হয়েছে।",
              "যে হিসাবগুলোর শর্ত পূরণ করা হবে, সেগুলো আবার চালু করা যেতে পারে বলে বাংলাদেশ ব্যাংক জানিয়েছে।"],
}
LOAN_LIMIT = {  # another Bangladesh Bank decision the same day: a different event
    "title": "Central bank relaxes single-borrower exposure limit for four state banks",
    "hook": "Bangladesh Bank relaxed the single-borrower exposure limit for four state-owned banks.",
    "headline_bn": "চার রাষ্ট্রায়ত্ত ব্যাংকের একক ঋণগ্রহীতা ঋণসীমা শিথিল করল বাংলাদেশ ব্যাংক",
    "what_happened": "বাংলাদেশ ব্যাংক চারটি রাষ্ট্রায়ত্ত ব্যাংকের একক ঋণগ্রহীতার ঋণসীমা মূলধনের ২৫ শতাংশ থেকে বাড়িয়েছে।",
    "facts": ["সরকারি খাদ্য আমদানি ও জ্বালানি কেনার ঋণে এই ছাড় প্রযোজ্য।"],
}
BANK_NOTES = [  # other banking notes: "বাংলাদেশ ব্যাংক", "হিসাব" and the like are common words
    ("বাংলাদেশ ব্যাংক নীতি সুদহার অপরিবর্তিত রাখল", "বাংলাদেশ ব্যাংক মুদ্রানীতিতে নীতি সুদহার ১০ শতাংশে অপরিবর্তিত রেখেছে।"),
    ("পদ্মা ব্যাংকের পর্ষদ ভেঙে প্রশাসক বসাল বাংলাদেশ ব্যাংক", "বাংলাদেশ ব্যাংক পদ্মা ব্যাংকের পর্ষদ ভেঙে দিয়ে প্রশাসক নিয়োগের নির্দেশ দিয়েছে।"),
    ("নভেম্বরে প্রবাসী আয় বেড়েছে", "বাংলাদেশ ব্যাংকের তথ্য অনুযায়ী নভেম্বরে প্রবাসী আয় বেড়েছে, ব্যাংক হিসাবে লেনদেন বেড়েছে।"),
    ("ঋণ পুনঃতফসিলের নীতিমালা কড়াকড়ি করল বাংলাদেশ ব্যাংক", "বাংলাদেশ ব্যাংক ঋণ পুনঃতফসিলের নতুন নির্দেশনা দিয়েছে; ব্যাংক হিসাব যাচাই করতে বলেছে।"),
    ("দুটি ডিজিটাল ব্যাংকের লাইসেন্স দিল বাংলাদেশ ব্যাংক", "বাংলাদেশ ব্যাংক দুটি ডিজিটাল ব্যাংকের লাইসেন্স দিয়েছে; গ্রাহক হিসাব খোলা যাবে অ্যাপে।"),
    ("সঞ্চয়পত্রের মুনাফার হার কমল", "জাতীয় সঞ্চয় অধিদপ্তর সঞ্চয়পত্রের মুনাফার হার কমিয়েছে; ব্যাংক হিসাবে মুনাফা জমা হবে।"),
    ("মোবাইল আর্থিক সেবায় লেনদেনের সীমা বাড়ল", "বাংলাদেশ ব্যাংক মোবাইল আর্থিক সেবায় দৈনিক লেনদেনের সীমা বাড়ানোর নির্দেশ দিয়েছে।"),
    ("খেলাপি ঋণ সেপ্টেম্বরে রেকর্ড ছাড়াল", "বাংলাদেশ ব্যাংকের হিসাবে সেপ্টেম্বর শেষে খেলাপি ঋণ রেকর্ড ছাড়িয়েছে।"),
]


def add_note(pipe, eid, note, score, topic="bd_banking_monetary", priority=6.0):
    ev = add_event(pipe.state, eid, note["title"], topic=topic, priority=priority, score=score, hook=note["hook"])
    ev["analysis"].update(headline_bn=note["headline_bn"], what_happened=note["what_happened"],
                          key_facts=[{"fact": f} for f in note["facts"]])
    return ev


def test_topup_takes_no_second_report_of_an_event_told_in_another_language(pipe):
    for i, (headline, text) in enumerate(BANK_NOTES):  # sent earlier: they only make the common words common
        ev = add_event(pipe.state, f"bank{i}", f"Banking story {i}", status="included", topic="bd_banking_monetary")
        ev["analysis"].update(headline_bn=headline, what_happened=text)
    add_note(pipe, "kyc_bn", KYC_BN, 74.5)
    add_note(pipe, "kyc_en", KYC_EN, 74.0)
    add_note(pipe, "loans", LOAN_LIMIT, 73.0)
    # The thin-day top-up takes two stories on the topic: the order once, and the other decision.
    picked = pipe._select(NOW)
    assert ids(picked) == ["kyc_bn", "loans"] and all(s.get("topup") for s in picked)
    # Notes are compared within a topic only: across topics they are not evidence enough.
    pipe.state["events"]["kyc_en"]["analysis"]["syllabus_topic"] = "bd_ict_digital"
    assert ids(pipe._select(NOW)) == ["kyc_bn", "kyc_en", "loans"]
