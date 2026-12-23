"""Quiz polls, feedback poll, channel, weekly/monthly revision, owner report,
daytime collection, topic balance and the second static-GK round."""

import json
from dataclasses import replace
from datetime import date, datetime, timedelta, timezone

import pytest

from app.__main__ import SAMPLE_DIR, offline_article_fetcher
from app.enrichment import enrich_static_gk
from app.llm import build_client
from app.llm.mock import MockProvider, ScriptedProvider
from app.pipeline import Pipeline, health_report, poll_results
from app.revision import entries_between, record_digest
from app.schedule_gate import decide
from app.scoring import rank_stories
from app.sources import load_sources
from app.state import StateStore
from app.subscribers import process_updates

from .conftest import NOW, FakeTelegram, no_sleep

OWNER = "999000"
FAKE_PDF = b"%PDF-1.4 fake"


@pytest.fixture
def full(full_settings):
    return replace(full_settings, telegram=replace(full_settings.telegram, owner_chat_id=OWNER, channel_id=""))


def make(settings, telegram=None, provider=None, pdf=None, app_feed=None):
    store = StateStore(settings.state_path, settings.state.retention_days, settings.state.max_run_history)
    return Pipeline(
        settings, load_sources(settings.config_dir), store, build_client(settings, provider or MockProvider(), sleep=no_sleep),
        offline_article_fetcher(settings, SAMPLE_DIR / "articles"), telegram=telegram,
        offline_feed_dir=SAMPLE_DIR / "feeds", pdf_builder=pdf, app_feed=app_feed,
    )


def state_of(settings):
    return json.loads(settings.state_path.read_text(encoding="utf-8"))


def test_mcqs_go_out_as_quiz_polls_then_feedback_poll_then_pdf(full):
    tg = FakeTelegram()
    r = make(full, tg, pdf=lambda html: FAKE_PDF).run(now=NOW)
    assert r.outcome == "delivered" and r.mcqs == 3
    quizzes = [p for _, p in tg.polls if "correct_option_id" in p]
    feedback = [p for _, p in tg.polls if p.get("allows_multiple_answers")]
    assert len(quizzes) == 3 and len(feedback) == 1
    assert all(q["question"].startswith("প্রশ্ন ") and len(q["options"]) == 4 for q in quizzes)
    assert feedback[0]["options"][-1] == "কোনোটিই নয়" and len(feedback[0]["options"]) == r.stories + 1
    text = "\n".join(t for c, t in tg.sent_to if c == "101")
    assert "নিচে ৩টি কুইজ" in text and "আজকের অনুশীলনী (৩টি MCQ)" not in text  # no duplicate text quiz
    assert tg.documents and tg.documents[0][0] == "101"
    state = state_of(full)
    assert len(state["polls"]) == 4 and {p["k"] for p in state["polls"].values()} == {"quiz", "poll"}


def test_poll_votes_are_recorded_and_reported(full):
    tg = FakeTelegram()
    make(full, tg).run(now=NOW)
    state = state_of(full)
    ed = state["editions"]["2026-10-23"]
    quiz = next(i for i in ed["chunks"] if i["kind"] == "quiz")
    fb = next(i for i in ed["chunks"] if i["kind"] == "poll")
    quiz_id = next(k for k, v in state["polls"].items() if v["i"] == quiz["index"])
    fb_id = next(k for k, v in state["polls"].items() if v["i"] == fb["index"])
    correct = quiz["poll"]["correct_option_id"]
    q_counts = [0, 0, 0, 0]
    q_counts[correct] = 3
    q_counts[(correct + 1) % 4] = 1
    updates = [
        {"update_id": 50, "poll": {"id": quiz_id, "total_voter_count": 4, "options": [{"voter_count": c} for c in q_counts]}},
        {"update_id": 51, "poll": {"id": fb_id, "total_voter_count": 2, "options": [{"voter_count": 2}] + [{"voter_count": 0}] * (len(fb["poll"]["options"]) - 1)}},
        {"update_id": 52, "poll": {"id": "someone-elses-poll", "options": []}},
    ]
    process_updates(state, updates, "", 0, NOW)
    assert poll_results(state, "2026-10-23", quiz["index"]) == (q_counts, 4)
    report = health_report(state, NOW.date(), full)
    assert "Quiz: 3/4 answers correct (75%)" in report and "Most useful" in report and "2 — ১." in report


def test_the_health_report_skips_a_damaged_digest(full):
    state = {"digest": {"a": "x", "b": {"date": None}, "c": {"date": NOW.date().isoformat(), "stories": [{"h": "x", "g": ["জিকে"]}, "y"]}}}
    assert "Static GK: 1/1 stories had verified GK" in health_report(state, NOW.date(), full)


def test_channel_gets_every_item_and_its_failure_never_blocks_subscribers(full):
    with_channel = replace(full, telegram=replace(full.telegram, channel_id="@bcs_test_ch"))
    tg = FakeTelegram(subscribers=2)
    r = make(with_channel, tg).run(now=NOW)
    assert r.outcome == "delivered"
    assert {c for c, _ in tg.sent_to} >= {"@bcs_test_ch", "101", "102"} and any(c == "@bcs_test_ch" for c, _ in tg.polls)
    ed = state_of(with_channel)["editions"]["2026-10-23"]
    assert ed["recipients"] == 2 and ed["channel_posted"] is True

    class NotAdmin(FakeTelegram):
        def send_message(self, chat_id, text):
            if str(chat_id) == "@other_ch":
                from app.telegram_delivery import TelegramError

                raise TelegramError("Bad Request: chat not found", permanent=True)
            return super().send_message(chat_id, text)

    other = replace(with_channel, state=replace(with_channel.state, path=str(with_channel.state_path) + ".2"),
                    telegram=replace(with_channel.telegram, channel_id="@other_ch"))
    tg2 = NotAdmin(subscribers=1)
    r2 = make(other, tg2).run(now=NOW)
    assert r2.outcome == "delivered" and any("channel @other_ch" in e for e in r2.errors)
    assert {c for c, _ in tg2.sent_to} >= {"101"}
    assert json.loads(other.state_path.read_text())["editions"]["2026-10-23"]["channel_posted"] is False


# Three unrelated storylines (the weekly revision shows one entry per
# storyline, so near-identical seeded headlines would be one entry).
SEEDED = [
    ("বাজেট ঘাটতি বাড়ল", "economy", "বাজেট", "ঘাটতি ৪,০৩৭ কোটি টাকা", "জাতীয় রাজস্ব বোর্ড ১৯৭২ সালে গঠিত হয়"),
    ("পদ্মা সেতুতে রেল চলাচল শুরু", "bangladesh_affairs", "মেগা প্রকল্প", "রেলপথের দৈর্ঘ্য ১৬৯ কিলোমিটার", "পদ্মা সেতুর দৈর্ঘ্য ৬.১৫ কিলোমিটার"),
    ("নতুন শিক্ষাক্রম চালু", "bangladesh_affairs", "শিক্ষা", "নতুন শিক্ষাক্রমে ১০টি বিষয়", "জাতীয় শিক্ষাক্রম ও পাঠ্যপুস্তক বোর্ড ১৯৮৩ সালে গঠিত হয়"),
]


def seed_digest(settings, days):
    """Earlier delivered editions, as the digest keeps them."""
    settings.state_path.parent.mkdir(parents=True, exist_ok=True)
    store = StateStore(settings.state_path)
    state = store.load()
    for i, day in enumerate(days):
        headline, subject, topic, fact, gk = SEEDED[i]
        story = {"event_id": f"old{i}", "primary_url": f"https://example.com/{i}", "primary_source": "The Daily Star",
                 "analysis": {"headline_bn": f"পুরোনো খবর {i}: {headline}", "categories": [subject],
                              "score": 80 - i, "syllabus_label": topic, "likely_question": "?",
                              "key_facts": [{"fact": fact, "evidence": "x", "prelims": True}],
                              "static_gk": [{"statement": gk}]}}
        record_digest(state, {"date": day, "edition_date": day}, [story], 40)
    store.save(state)


def test_friday_edition_adds_the_weekly_revision(full):
    seed_digest(full, ["2026-10-19", "2026-10-21", "2026-10-15"])  # the 15th is outside the week
    tg = FakeTelegram()
    make(full, tg).run(now=NOW)  # 2026-10-23 is a Friday
    text = "\n".join(t for c, t in tg.sent_to if c == "101")
    assert "সাপ্তাহিক রিভিশন" in text and "পুরোনো খবর 0" in text and "পুরোনো খবর 1" in text
    assert "পুরোনো খবর 2" not in text
    weekly = state_of(full)["editions"]["2026-10-23"]["weekly"]
    assert weekly["from"] == "2026-10-17" and len(weekly["entries"]) >= 3  # 2 earlier days + today's stories


def test_first_of_month_brings_last_months_pdf(full):
    seed_digest(full, ["2026-11-03", "2026-11-20", "2026-10-30"])
    built = []

    def builder(html):
        built.append(html)
        return FAKE_PDF

    tg = FakeTelegram()
    dec1 = datetime(2026, 12, 1, 2, 0, tzinfo=timezone.utc)
    make(full, tg, pdf=builder).run(now=dec1)
    names = [d[1] for d in tg.documents]
    assert "Prattohik-Monthly-2026-11.pdf" in names
    monthly_html = next(h for h in built if "মাসিক কারেন্ট অ্যাফেয়ার্স" in h)
    assert "পুরোনো খবর 0" in monthly_html and "পুরোনো খবর 1" in monthly_html and "পুরোনো খবর 2" not in monthly_html
    assert '<div class="meta">প্রাত্যহিক · নভেম্বর ২০২৬ · ' in monthly_html


def app_file(root, day, story_id, headline, facts, gk, **more):
    """The app feed's file of an edition with one story, as far as the revisions read it."""
    story = {"id": story_id, "headline": headline, "facts": [{"text": f, "prelims": p} for f, p in facts], "gk": gk, "sources": []}
    path = root / "v1" / "editions" / f"{day}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"key": day, "date": day, "stories": [story], **more}, ensure_ascii=False), encoding="utf-8")


def test_what_a_person_has_corrected_goes_out_corrected_on_friday_and_in_the_months_pdf(full, tmp_path):
    """The notes of the first month were held against their articles and corrected in the
    app's feed: a wrong figure must not come back in the revision or in the month's PDF."""
    seed_digest(full, ["2026-10-19", "2026-10-21"])
    root = tmp_path / "feed"
    right = [("ঘাটতি ৪,০৭৩ কোটি টাকা", True), ("তিনি এ কথা বলেন", True), ("বাজেটের আকার ৭ লাখ কোটি টাকা", False)]
    app_file(root, "2026-10-19", "old0", "ঠিক করা খবর: বাজেট ঘাটতি বাড়ল", right, ["জাতীয় রাজস্ব বোর্ড ১৯৭২ সালে গঠিত হয়"], rev=2)
    app_file(root, "2026-10-21", "old1", "কেউ ঠিক করেনি", [("x", True)], [])  # as the engine wrote it: no rev
    tg = FakeTelegram()
    make(full, tg, app_feed=root).run(now=NOW)  # a Friday
    text = "\n".join(t for c, t in tg.sent_to if c == "101")
    assert "ঠিক করা খবর: বাজেট ঘাটতি বাড়ল" in text and "৪,০৭৩" in text and "৪,০৩৭" not in text
    assert "পুরোনো খবর 0" not in text and "পুরোনো খবর 1" in text and "কেউ ঠিক করেনি" not in text
    built = []
    nov1 = datetime(2026, 11, 1, 2, 0, tzinfo=timezone.utc)
    make(full, FakeTelegram(), pdf=lambda html: built.append(html) or FAKE_PDF, app_feed=root).run(now=nov1)
    month = next(h for h in built if "মাসিক কারেন্ট অ্যাফেয়ার্স" in h)
    assert "৪,০৭৩" in month and "৪,০৩৭" not in month and "পুরোনো খবর 1" in month
    assert "৪,০৩৭" in json.dumps(state_of(full)["digest"], ensure_ascii=False), "the engine's own store stays as it was sent"


def test_a_digest_as_corrected():
    asked = ["জাতীয় রাজস্ব বোর্ড কবে গঠিত হয়?", "১৯৭২", "1972"]
    sent = {"eid": "a", "h": "আগের শিরোনাম", "f": ["ভুল"], "g": ["বোর্ড ১৯৭২ সালে গঠিত হয়", "ভুল জ্ঞান"], "gq": [asked, ["?", "ভুল", "x"]], "u": "https://x.test/1"}
    gone, older = {"eid": "b", "h": "বাদ দেওয়া খবর", "f": []}, {"h": "পুরোনো", "f": [], "u": "https://x.test/2"}
    state = {"digest": {"2026-10-19": {"date": "2026-10-19", "stories": [sent, gone, older]}}}
    facts = [{"text": t, "prelims": p} for t, p in (("এ বছর বেড়েছে", True), ("২০২৬ সালে বেড়েছে", False), ("২০২৫ সালে কমেছে", False), ("২০২৪ সালে কমেছে", False))]
    story = {"id": "a", "headline": "ঠিক শিরোনাম", "facts": facts, "gk": ["বোর্ড ১৯৭২ সালে গঠিত হয়", "ঠিক জ্ঞান"], "sources": []}
    link = {"name": "X", "url": "https://x.test/2"}
    edition = {"stories": [story, {**story, "id": "c", "headline": "পুরোনো, ঠিক করা", "facts": [], "gk": [], "sources": [link]}]}

    def read(doc):
        return [s for _day, s in entries_between(state, date(2026, 10, 1), date(2026, 10, 31), {"2026-10-19": doc}.get)]

    first, second = read(edition)  # the story that was taken out of the file is out here too
    assert first == {**sent, "h": "ঠিক শিরোনাম", "f": ["২০২৬ সালে বেড়েছে", "২০২৫ সালে কমেছে"], "g": story["gk"], "gq": [asked, ["", "", ""]]}
    assert second["h"] == "পুরোনো, ঠিক করা", "without an event's id its report's link tells"
    for damaged in ({"stories": None}, {}, {"stories": [{"id": "a"}]}, {"stories": ["x"]}):
        assert read(damaged) == [sent, gone, older], "as sent"
    assert read(None) == [sent, gone, older]


def test_owner_gets_the_weekly_report_once(full):
    tg = FakeTelegram()
    make(full, tg).run(now=NOW)
    owner_msgs = [t for c, t in tg.sent_to if c == OWNER]
    assert len(owner_msgs) == 1 and "Weekly health report" in owner_msgs[0]
    tg2 = FakeTelegram()
    make(full, tg2).run(now=NOW + timedelta(hours=1))  # already delivered; no second report
    assert not [t for c, t in tg2.sent_to if c == OWNER]


def test_crash_notice_goes_only_to_the_owner(monkeypatch, tmp_path):
    from app import __main__ as cli

    sent = []

    class Client:
        def send_message(self, chat_id, text):
            sent.append(str(chat_id))

    monkeypatch.setenv("BCS_STATE_PATH", str(tmp_path / "state.json"))
    monkeypatch.setenv("BCS_OUTPUT_DIR", str(tmp_path / "out"))
    monkeypatch.setenv("TELE_BOT_TOKEN", "123:abc")
    monkeypatch.setenv("TELE_OWNER_CHAT_ID", OWNER)
    monkeypatch.setattr(cli, "make_telegram", lambda settings: Client())
    assert cli.main(["notify-failure"]) == 0
    assert sent == [OWNER]


def test_collect_only_reads_feeds_and_start_messages_without_ai(full):
    class NoAI(MockProvider):
        def generate_raw(self, request):
            raise AssertionError("collect must not call the model")

    tg = FakeTelegram(subscribers=2)
    stats = make(full, tg, provider=NoAI()).collect_only(now=NOW)
    assert stats["new_articles"] > 0 and stats["sources_ok"] >= 1
    state = state_of(full)
    assert state["collection"]["last_at"] and len([s for s in state["subscribers"].values() if s["status"] == "active"]) == 2
    assert tg.sent == [] and len(tg.replies) == 2  # welcomes only
    # The next briefing screens what was collected.
    assert any(e["status"] == "new" for e in state["events"].values())


def test_gate_collects_between_briefings(full):
    def dhaka(h, m=0):
        return datetime(2026, 11, 21, h, m, tzinfo=timezone.utc) - timedelta(hours=6)

    delivered = {"schema_version": 2, "editions": {"2026-11-21": {"date": "2026-11-21", "status": "delivered"}}}
    d = decide(delivered, dhaka(14), full)
    assert d.run is False and d.collect is True and "never collected" in d.reason
    recent = {**delivered, "collection": {"last_at": (dhaka(12)).isoformat()}}
    assert decide(recent, dhaka(14), full).collect is False  # collected 2 h ago
    assert decide(recent, dhaka(16, 30), full).collect is True  # 4.5 h ago
    # Briefing work always wins over collecting.
    building = {"schema_version": 2, "editions": {}}
    d = decide(building, dhaka(8, 10), full)
    assert d.run is True and d.collect is False


def story(eid, score, subject, topic):
    return {"event_id": eid, "score": score, "analysis": {"syllabus_topic": topic, "categories": [subject]}}


def test_ranking_keeps_a_slot_for_science_and_caps_a_subject():
    stories = [story(f"e{i}", 90 - i, "economy", f"t{i}") for i in range(6)] + [story("sci", 70, "science_technology", "sci_space")]
    picked = rank_stories(stories, 65, 5, 1, 3, ("science_technology",))
    ids = [s["event_id"] for s in picked]
    assert "sci" in ids and sum(1 for s in picked if s["analysis"]["categories"] == ["economy"]) == 3
    # No eligible science story: nothing is forced in.
    low = [story(f"e{i}", 90 - i, "economy", f"t{i}") for i in range(4)] + [story("sci", 50, "science_technology", "sci_space")]
    assert "sci" not in [s["event_id"] for s in rank_stories(low, 65, 5, 1, 0, ("science_technology",))]


def test_second_gk_round_fills_stories_left_without(settings):
    def st(eid, h):
        return {"event_id": eid, "primary_url": "https://example.com", "primary_source": "X",
                "analysis": {"headline_bn": h, "what_happened": "", "categories": ["economy"], "key_facts": []}}

    item = {"statement": "জাতিসংঘ ১৯৪৫ সালে প্রতিষ্ঠিত হয়।", "question": "জাতিসংঘ কোন সালে প্রতিষ্ঠিত হয়?", "answer": "১৯৪৫", "answer_en": "1945", "kind": "year"}
    item2 = {"statement": "বিশ্বব্যাংকের সদর দপ্তর ওয়াশিংটন ডিসিতে।", "question": "বিশ্বব্যাংকের সদর দপ্তর কোথায়?", "answer": "ওয়াশিংটন ডিসি", "answer_en": "Washington", "kind": "place"}
    audit_ok = {"items": [{"id": "a1", "verdict": "true", "static": True, "contested": False, "contradicts_story": False, "restates_story": False}]}
    prov = ScriptedProvider([
        {"items": [{**item, "story": "s1"}]}, {"answers": [{"id": "g1", "answer_en": "1945", "sure": True, "static": True}]}, audit_ok,
        {"items": [{**item2, "story": "s1"}]}, {"answers": [{"id": "g1", "answer_en": "Washington", "sure": True, "static": True}]}, audit_ok,
    ])
    out = enrich_static_gk(build_client(settings, prov, sleep=no_sleep), [st("a", "জাতিসংঘের অধিবেশন"), st("b", "বিশ্বব্যাংকের ঋণ")])
    assert [r.task for r in prov.requests] == ["static_gk", "static_gk_check", "static_gk_audit"] * 2
    second = prov.requests[3].prompt
    assert "SECOND TRY" in second and "জাতিসংঘের অধিবেশন" not in second
    # The second round no longer asks for the trivia it used to produce.
    assert "No capitals, headquarters or abbreviations" in second and "(capital," not in second
    assert set(out.items) == {"a", "b"}


def test_second_gk_round_needs_budget_for_all_its_calls(settings):
    """Propose, check and audit, with the MCQs still to come: below five calls
    left, the stories stay without GK rather than run out mid-way."""
    st = {"event_id": "a", "primary_url": "https://example.com", "primary_source": "X",
          "analysis": {"headline_bn": "জাতিসংঘের অধিবেশন", "what_happened": "", "categories": ["economy"], "key_facts": []}}
    client = build_client(replace(settings, llm=replace(settings.llm, max_calls_per_run=5)), ScriptedProvider([{"items": []}]), sleep=no_sleep)
    out = enrich_static_gk(client, [st])
    assert client.calls_made == 1 and out.items == {}


def test_cost_estimate_counts_cached_input_cheaper(make_pipeline):
    pipe = make_pipeline()
    full_price = pipe._estimated_cost({"openai": {"input_tokens": 1_000_000, "cached_input_tokens": 0, "output_tokens": 0}})
    cached = pipe._estimated_cost({"openai": {"input_tokens": 1_000_000, "cached_input_tokens": 800_000, "output_tokens": 0}})
    assert full_price == 0.75 and cached == round(0.2 * 0.75 + 0.8 * 0.075, 4)


def test_disabled_sources_leave_source_health(make_pipeline, settings):
    pipe = make_pipeline(telegram=FakeTelegram())
    pipe.state = pipe.store.load()
    pipe.state["source_health"]["dhakatribune"] = {"consecutive_failures": 2}
    pipe._update_source_health([], NOW)
    assert "dhakatribune" not in pipe.state["source_health"]


def test_a_feed_problem_is_mentioned_only_after_about_a_day(make_pipeline):
    """The overnight wait reads the feeds every couple of hours, so three failed
    reads in a row can be a short outage: the edition mentions a feed only once
    it has also been failing for a day."""
    from app.collector import SourceReport
    from app.util import iso

    pipe = make_pipeline(telegram=FakeTelegram())
    pipe.state = pipe.store.load()
    src = next(s for s in pipe.sources if s.collectable)
    for hours in (0, 2, 4):
        pipe._update_source_health([SourceReport(src.id, ok=False, error="timeout")], NOW + timedelta(hours=hours))
    h = pipe.state["source_health"][src.id]
    assert h["consecutive_failures"] == 3 and h["failing_since"] == iso(NOW)
    assert pipe._source_notices(NOW + timedelta(hours=4)) == []
    assert src.name in pipe._source_notices(NOW + timedelta(hours=24))[0]
    pipe._update_source_health([SourceReport(src.id, ok=True, item_count=5)], NOW + timedelta(hours=25))
    assert "failing_since" not in pipe.state["source_health"][src.id]
    assert pipe._source_notices(NOW + timedelta(hours=26)) == []
    # Records from before failing_since existed: the last success stands in.
    pipe.state["source_health"][src.id] = {"consecutive_failures": 4, "last_success": iso(NOW - timedelta(days=3))}
    pipe._update_source_health([SourceReport(src.id, ok=False, error="timeout")], NOW)
    assert pipe.state["source_health"][src.id]["failing_since"] == iso(NOW - timedelta(days=3))
    assert pipe._source_notices(NOW)
    # A failing_since older than the last success (left by older code) is stale.
    pipe.state["source_health"][src.id] = {
        "consecutive_failures": 2, "failing_since": iso(NOW - timedelta(days=3)), "last_success": iso(NOW - timedelta(hours=6)),
    }
    pipe._update_source_health([SourceReport(src.id, ok=False, error="timeout")], NOW)
    assert pipe.state["source_health"][src.id]["failing_since"] == iso(NOW - timedelta(hours=6))
    assert pipe._source_notices(NOW) == []
    # The daily build starts a few minutes earlier or later: 23 h 55 min counts.
    pipe.state["source_health"][src.id] = {"consecutive_failures": 8, "failing_since": iso(NOW - timedelta(hours=23, minutes=55))}
    assert pipe._source_notices(NOW)
