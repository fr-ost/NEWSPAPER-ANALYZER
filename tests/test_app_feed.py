"""The public app feed (app/feed.py): what goes in, what never does, and
how the archive keeps editions whose stories have left the state."""

import copy
import json
from dataclasses import replace

import pytest

from app.__main__ import EXIT_LEFT_OUT, main
from app.feed import HEADERS_FILE, edition_order, feed_story, load_public_state, write_feed
from app.render import CLAIMS_NOTE, GK_NOTE
from app.util import group_figures

from .conftest import NOW, FakeTelegram


@pytest.fixture(autouse=True)
def no_app_settings(monkeypatch):
    """The real config/app.json is the owner's to change: no test may hang on
    it, as the tests run right before the morning's edition."""
    monkeypatch.setattr("app.__main__.load_app_config", lambda path, today, previous=None: (None, []))


def delivered(make_pipeline, settings, tg=None):
    """Deliver the sample edition; return (pipeline, public state)."""
    pipe = make_pipeline(telegram=tg or FakeTelegram(subscribers=2))
    assert pipe.run(now=NOW).outcome == "delivered"
    state = load_public_state(settings.state_path)
    pipe.state = state
    return pipe, state


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def test_feed_writes_each_delivered_edition_with_an_index_and_latest(make_pipeline, settings, sources, tmp_path):
    pipe, state = delivered(make_pipeline, settings)
    root = tmp_path / "feed"
    report = write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of)
    assert report["written"] == ["2026-10-23"] and report["latest"] == "2026-10-23" and report["editions"] == 1
    edition = read(root / "v1" / "editions" / "2026-10-23.json")
    assert (root / "v1" / "latest.json").read_text(encoding="utf-8") == (root / "v1" / "editions" / "2026-10-23.json").read_text(encoding="utf-8")
    assert (root / "_headers").read_text(encoding="utf-8") == HEADERS_FILE
    index = read(root / "v1" / "index.json")
    assert index["latest"] == "2026-10-23" and [e["key"] for e in index["editions"]] == ["2026-10-23"]
    ed = state["editions"]["2026-10-23"]
    assert edition["schema"] == 1 and edition["kind"] == "daily" and edition["date_bn"] == "২৩ অক্টোবর ২০২৬"
    assert [s["id"] for s in edition["stories"]] == ed["story_event_ids"]
    assert index["editions"][0]["headlines"] == [s["headline"] for s in edition["stories"]][:3]
    assert len(edition["mcqs"]) == len(ed["mcqs"]) and all(0 <= q["answer"] < len(q["options"]) for q in edition["mcqs"])
    for story, eid in zip(edition["stories"], ed["story_event_ids"]):
        note = state["events"][eid]["analysis"]
        assert story["headline"] == note["headline_bn"] and story["what_happened"] == note["what_happened"]
        # Facts keep their prelims flag; claims stay apart from facts.
        assert [(f["text"], f["prelims"]) for f in story["facts"]] == [(f["fact"], bool(f.get("prelims"))) for f in note["key_facts"]]
        assert [c["text"] for c in story["claims"]] == [c["claim"] for c in note.get("attributed_claims") or []]
        assert story["sources"] and all(link["url"].startswith(("https://", "http://")) for link in story["sources"])
    # The wording that marks each part's provenance travels with the edition.
    assert edition["notes"]["gk"] == GK_NOTE and edition["notes"]["claims"] == CLAIMS_NOTE


def test_feed_holds_nothing_about_subscribers_or_deliveries(make_pipeline, settings, sources, tmp_path):
    pipe, state = delivered(make_pipeline, settings, FakeTelegram(subscribers=3))
    write_feed(state, tmp_path / "feed", sources, pipe._story_for_event, pipe._articles_of)
    text = "".join(p.read_text(encoding="utf-8") for p in sorted((tmp_path / "feed").rglob("*")) if p.is_file())
    for private in ('"recipients"', '"deliveries"', "chat_id", "subscriber", "User101", "User102", '"chunks"', "message_id", "poll_id"):
        assert private not in text


def test_feed_is_idempotent_and_keeps_editions_whose_stories_left_the_state(make_pipeline, settings, sources, tmp_path):
    pipe, state = delivered(make_pipeline, settings)
    root = tmp_path / "feed"
    write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of)
    before = {p: p.read_bytes() for p in root.rglob("*") if p.is_file()}
    assert write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of)["changed"] == []
    # Events leave the state after state.retention_days: the file written earlier stays, still in the index.
    pruned = copy.deepcopy(state)
    for eid in pruned["editions"]["2026-10-23"]["story_event_ids"]:
        del pruned["events"][eid]
    pipe.state = pruned
    report = write_feed(pruned, root, sources, pipe._story_for_event, pipe._articles_of)
    assert report["unavailable"] == 1 and report["changed"] == [] and report["latest"] == "2026-10-23"
    assert {p: p.read_bytes() for p in root.rglob("*") if p.is_file()} == before


def test_an_edition_file_is_kept_as_written_after_two_days(make_pipeline, settings, sources, tmp_path):
    from datetime import date

    pipe, state = delivered(make_pipeline, settings)
    root = tmp_path / "feed"
    path = root / "v1" / "editions" / "2026-10-23.json"
    write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of, today=date(2026, 10, 23))
    eid = state["editions"]["2026-10-23"]["story_event_ids"][0]
    state["events"][eid]["analysis"]["headline_bn"] = "সংশোধিত শিরোনাম"
    write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of, today=date(2026, 10, 25))
    assert read(path)["stories"][0]["headline"] == "সংশোধিত শিরোনাম"  # still rewritten two days on
    # Later, pruning could only take parts away: the file stays as written.
    state["events"][eid]["analysis"]["headline_bn"] = "আরও পরে বদলানো"
    report = write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of, today=date(2026, 10, 26))
    assert report["written"] == [] and read(path)["stories"][0]["headline"] == "সংশোধিত শিরোনাম"


def test_an_edition_goes_in_when_its_sending_starts_and_is_new_once(make_pipeline, settings, sources, tmp_path):
    # Messages go round by round (101 #1, 102 #1, 101 #2, ...): the 3rd call
    # fails, so 101 stays pending and the edition stays "delivering".
    assert make_pipeline(telegram=FakeTelegram(subscribers=2, fail_on={3})).run(now=NOW).outcome == "failed"
    state = load_public_state(settings.state_path)
    assert state["editions"]["2026-10-23"]["status"] == "delivering"
    pipe = make_pipeline()
    pipe.state = state
    root = tmp_path / "feed"
    report = write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of)
    # The app gets it now (and its push announces it), not when the last send lands.
    assert report["created"] == report["written"] == ["2026-10-23"] and report["latest"] == "2026-10-23"
    path = root / "v1" / "editions" / "2026-10-23.json"
    assert read(path)["delivered_at"] is None
    # The last send lands: the file is brought up to date, but it is not new.
    assert make_pipeline(telegram=FakeTelegram(subscribers=2)).run(now=NOW).outcome == "delivered"
    state = load_public_state(settings.state_path)
    pipe.state = state
    report = write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of)
    assert report["created"] == [] and report["written"] == ["2026-10-23"]
    assert read(path)["delivered_at"] == state["editions"]["2026-10-23"]["delivered_at"]


def test_feed_skips_undelivered_dry_run_empty_and_odd_editions(make_pipeline, settings, sources, tmp_path):
    pipe, state = delivered(make_pipeline, settings)
    ed = state["editions"]["2026-10-23"]
    state["editions"] = {
        "2026-10-24": {**ed, "date": "2026-10-24", "status": "ready"},
        "2026-10-25": {**ed, "date": "2026-10-25", "dry_run": True},
        "2026-10-26": {**ed, "date": "2026-10-26", "story_event_ids": []},  # a day without relevant news
        "../../etc/x": {**ed, "date": "../../etc/x"},
        "2026-10-27-evil": {**ed, "date": "2026-10-27-evil"},
    }
    report = write_feed(state, tmp_path / "feed", sources, pipe._story_for_event, pipe._articles_of)
    assert report["written"] == [] and report["latest"] is None
    assert not (tmp_path / "feed").exists() and not (tmp_path / "etc").exists()


def test_the_app_opens_on_the_newest_daily_edition_and_lists_extras(make_pipeline, settings, sources, tmp_path):
    pipe, state = delivered(make_pipeline, settings)
    ed = state["editions"]["2026-10-23"]
    for n in (1, 2, 10):  # extra editions of the day, sent later
        state["editions"][f"2026-10-23-m{n}"] = {**ed, "date": f"2026-10-23-m{n}"}
    root = tmp_path / "feed"
    report = write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of)
    index = read(root / "v1" / "index.json")
    assert [e["key"] for e in index["editions"]] == ["2026-10-23-m10", "2026-10-23-m2", "2026-10-23-m1", "2026-10-23"]
    assert report["latest"] == index["latest"] == "2026-10-23"
    assert read(root / "v1" / "latest.json")["kind"] == "daily"
    extra = read(root / "v1" / "editions" / "2026-10-23-m2.json")
    assert extra["kind"] == "extra" and "অতিরিক্ত" in extra["title"]
    assert sorted(["2026-10-23-m9", "2026-10-23-m10", "2026-10-22"], key=edition_order) == ["2026-10-22", "2026-10-23-m9", "2026-10-23-m10"]


def test_only_http_links_reach_the_feed_and_text_stays_plain(sources):
    note = {
        "headline_bn": "<b>শিরোনাম</b>",
        "categories": ["economy", "not_a_subject"],
        "score": 81.6,
        "what_happened": "ঘটনা <script>x</script>",
        "key_facts": [{"fact": "তথ্য ১", "prelims": True}, {"fact": "  "}, "not a fact"],
        "attributed_claims": [{"attributed_to": "মন্ত্রী", "claim": "দাবি"}],
        "static_gk": [{"statement": "জনসংখ্যা 12345678 জন"}],
        "exam_focus": "nonsense",
    }
    story = {
        "event_id": "ev_1",
        "analysis": note,
        "links": [("Good", "https://example.com/a"), ("Bad", "javascript:alert(1)"), ("Ftp", "ftp://example.com/x")],
        "published_at": "2026-10-22T19:30:00+00:00",  # 01:30 on the 23rd in Dhaka
        "date_status": "ok",
    }
    out = feed_story(1, story, sources)
    assert out["sources"] == [{"name": "Good", "url": "https://example.com/a"}]
    # Text is passed as it is (the app shows it as plain text), never turned into markup.
    assert out["headline"] == "<b>শিরোনাম</b>" and out["what_happened"] == "ঘটনা <script>x</script>"
    assert out["facts"] == [{"text": "তথ্য ১", "prelims": True}]
    assert out["subjects"] == [{"id": "economy", "name": "অর্থনীতি"}] and out["focus"] == "prelims" and out["score"] == 82
    assert out["published"] == "2026-10-23" and out["gk"] == [group_figures("জনসংখ্যা 12345678 জন")]  # as the quiz shows it
    undated = feed_story(1, {**story, "date_status": "missing"}, sources)
    assert undated["published"] is None


def test_a_bodys_website_is_named_once_and_never_beside_its_own_article(sources):
    def body(name, homepage, kind="official"):
        return replace(sources[0], name=name, homepage=homepage, type=kind, aliases=())

    bodies = [
        body("UN News — Asia", "https://news.un.org/en/", "international_org"),
        body("UN News — All", "https://news.un.org/en/", "international_org"),
        body("Bangladesh Bank", "https://www.bb.org.bd/"),
        body("Some Paper", "https://paper.example/", "newspaper"),
    ]
    note = {"headline_bn": "শিরোনাম", "institutions": ["UN News", "Bangladesh Bank", "Some Paper"]}

    def websites(url):
        story = {"event_id": "ev_1", "analysis": note, "links": [("Paper", url)]}
        return [link["url"] for link in feed_story(1, story, bodies)["official"]]

    assert websites("https://paper.example/a") == ["https://news.un.org/en/", "https://www.bb.org.bd/"]
    assert websites("https://news.un.org/feed/view/en/story/2026/12/1") == ["https://www.bb.org.bd/"]


def test_cli_feed_reads_only_the_public_state(make_pipeline, settings, monkeypatch, tmp_path, capsys):
    delivered(make_pipeline, settings)
    # As in the workflow: a private stub and an encrypted file this command never opens.
    raw = json.loads(settings.state_path.read_text(encoding="utf-8"))
    raw["private"] = {"file": "state.private.enc", "sha256": "0" * 64}
    settings.state_path.write_text(json.dumps(raw), encoding="utf-8")
    private = settings.state_path.with_name("state.private.enc")
    private.write_bytes(b"opaque ciphertext")
    state_before = settings.state_path.read_bytes()
    monkeypatch.setenv("BCS_STATE_PATH", str(settings.state_path))
    monkeypatch.setenv("BCS_OUTPUT_DIR", str(tmp_path / "out"))
    monkeypatch.setenv("BCS_ENCRYPT_PRIVATE", "1")  # even so: no key needed, nothing decrypted
    assert main(["feed", "--dir", str(tmp_path / "feed")]) == 0
    assert json.loads(capsys.readouterr().out)["written"] == ["2026-10-23"]
    assert settings.state_path.read_bytes() == state_before and private.read_bytes() == b"opaque ciphertext"
    assert (tmp_path / "feed" / "v1" / "editions" / "2026-10-23.json").exists()
    # For the push step: what this run added to the feed. A second run adds nothing.
    assert read(tmp_path / "out" / "feed-result.json")["created"] == ["2026-10-23"]
    assert main(["feed", "--dir", str(tmp_path / "feed")]) == 0
    assert read(tmp_path / "out" / "feed-result.json")["created"] == []


def test_cli_feed_ends_with_an_error_when_a_file_was_left_out(make_pipeline, settings, monkeypatch, tmp_path, capsys):
    """Whoever corrects an edition by hand must notice that it isn't in the
    archive; the workflow knows the code and publishes the rest."""
    delivered(make_pipeline, settings)
    monkeypatch.setenv("BCS_STATE_PATH", str(settings.state_path))
    monkeypatch.setenv("BCS_OUTPUT_DIR", str(tmp_path / "out"))
    folder = tmp_path / "feed" / "v1" / "editions"
    folder.mkdir(parents=True)
    (folder / "2026-10-20.json").write_text('{"key": "2026-10-20", "rev": 2,', encoding="utf-8")
    assert main(["feed", "--dir", str(tmp_path / "feed")]) == EXIT_LEFT_OUT not in (0, 1, 2, 3)
    out = capsys.readouterr()
    assert "::warning title=App feed::Not in the archive's index: 2026-10-20.json." in out.err
    report = read(tmp_path / "out" / "feed-result.json")  # the push still finds the new edition
    assert report == json.loads(out.out) and report["left_out"] == ["2026-10-20.json"] and report["created"] == ["2026-10-23"]
    assert [e["key"] for e in read(folder.parent / "index.json")["editions"]] == ["2026-10-23"]
    (folder / "2026-10-20.json").unlink()
    assert main(["feed", "--dir", str(tmp_path / "feed")]) == 0


def test_cli_feed_fails_cleanly_on_an_unreadable_state(monkeypatch, tmp_path):
    state = tmp_path / "state" / "state.json"
    state.parent.mkdir()
    state.write_text("{not json", encoding="utf-8")
    monkeypatch.setenv("BCS_STATE_PATH", str(state))
    monkeypatch.setenv("BCS_OUTPUT_DIR", str(tmp_path / "out"))
    stale = tmp_path / "out" / "feed-result.json"  # an earlier run's report: the push must not act on it
    stale.parent.mkdir()
    stale.write_text(json.dumps({"created": ["2026-10-23"]}), encoding="utf-8")
    assert main(["feed", "--dir", str(tmp_path / "feed")]) == 1
    assert state.read_text(encoding="utf-8") == "{not json" and not (tmp_path / "feed").exists() and not stale.exists()
