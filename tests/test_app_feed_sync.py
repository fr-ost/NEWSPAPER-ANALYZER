"""What the phones' sync relies on (app/feed.py, app/app_config.py): hashes,
the time of the last change, and config/app.json."""

import hashlib
import json
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

import pytest

from app.app_config import checked, feed_base, load, own_page, update_page
from app.feed import feed_mcq, feed_story, write_feed

from .test_app_feed import delivered, read

T0 = datetime(2026, 10, 23, 2, 0, 30, tzinfo=timezone.utc)


def write(pipe, state, sources, root, **kw):
    return write_feed(state, root, sources, pipe._story_for_event, pipe._articles_of, **kw)


def test_the_index_names_each_files_hash_and_moves_its_time_only_with_a_change(make_pipeline, settings, sources, tmp_path):
    pipe, state = delivered(make_pipeline, settings)
    root = tmp_path / "feed"
    write(pipe, state, sources, root, now=T0)
    index, body = read(root / "v1" / "index.json"), (root / "v1" / "editions" / "2026-10-23.json").read_bytes()
    entry = index["editions"][0]
    assert entry["hash"] == hashlib.sha256(body).hexdigest()[:16] and entry["bytes"] == len(body)
    assert index["updated_at"] == "2026-10-23T02:00:30Z"
    assert write(pipe, state, sources, root, now=T0 + timedelta(hours=5))["changed"] == []
    assert read(root / "v1" / "index.json")["updated_at"] == "2026-10-23T02:00:30Z"
    # A file corrected by hand long after its date: a new hash and a new time.
    path = root / "v1" / "editions" / "2026-10-23.json"
    edition = read(path)
    edition["stories"][0]["what_happened"] = "সংশোধিত"
    path.write_text(json.dumps(edition, ensure_ascii=False), encoding="utf-8")
    report = write(pipe, state, sources, root, now=T0 + timedelta(days=90), today=date(2027, 1, 21))
    again = read(root / "v1" / "index.json")
    assert report["changed"] == ["latest", "index"] and again["updated_at"] == "2027-01-21T02:00:30Z"
    assert again["editions"][0]["hash"] == hashlib.sha256(path.read_bytes()).hexdigest()[:16] != entry["hash"]


def test_an_edition_corrected_by_hand_is_never_written_over(make_pipeline, settings, sources, tmp_path):
    pipe, state = delivered(make_pipeline, settings)
    root = tmp_path / "feed"
    write(pipe, state, sources, root, now=T0)
    path = root / "v1" / "editions" / "2026-10-23.json"
    edition = read(path)
    whole = edition["stories"][0]["what_happened"]

    def correct(rev, text="সংশোধিত"):
        edition["stories"][0]["what_happened"] = text
        path.write_text(json.dumps({**edition, "rev": rev}, ensure_ascii=False), encoding="utf-8")
        return write(pipe, state, sources, root, now=T0 + timedelta(hours=1), today=date(2026, 10, 23))

    report = correct(2)  # on the edition's own day, when the state would still rewrite it
    assert report["written"] == [] and report["created"] == [] and read(path)["stories"][0]["what_happened"] == "সংশোধিত"
    assert report["changed"] == ["latest", "index"] and read(root / "v1" / "latest.json")["rev"] == 2
    entry = read(root / "v1" / "index.json")["editions"][0]
    assert entry["hash"] == hashlib.sha256(path.read_bytes()).hexdigest()[:16]
    # The engine's own mark: written from the state again.
    assert correct(1)["written"] == ["2026-10-23"] and read(path)["stories"][0]["what_happened"] == whole
    # A slip never costs the correction. The command ends with an error instead.
    for slip in ("2", None, True):
        report = correct(slip)
        assert report["written"] == [] and report["left_out"] == ["2026-10-23.json"] and read(path)["stories"][0]["what_happened"] == "সংশোধিত"
    path.write_text(path.read_text(encoding="utf-8").replace('"stories"', ',"stories"'), encoding="utf-8")
    report = write(pipe, state, sources, root, now=T0, today=date(2026, 10, 23))
    assert report["left_out"] == ["2026-10-23.json"] and "সংশোধিত" in path.read_text(encoding="utf-8")


def test_a_file_that_is_not_its_names_edition_stays_out_of_the_index(make_pipeline, settings, sources, tmp_path, caplog):
    """A file corrected by hand with another edition's date went into the index
    as it was, and no phone got any further edition."""
    pipe, state = delivered(make_pipeline, settings)
    root = tmp_path / "feed"
    write(pipe, state, sources, root, now=T0)
    folder = root / "v1" / "editions"
    good = read(folder / "2026-10-23.json")

    def put(name, **changes):
        (folder / name).write_text(json.dumps({**good, "key": name.removesuffix(".json"), "date": name[:10], "rev": 2, **changes}, ensure_ascii=False), encoding="utf-8")

    put("2026-10-22.json")
    put("2026-10-22-m1.json", kind="extra")
    put("2026-10-21.json", date="2026-10-22")
    put("2026-10-20.json", date=None)
    put("2026-10-19.json", key="2026-10-18")
    put("2026-10-17 (copy).json")
    (folder / "2026-10-16.json").write_text("[]", encoding="utf-8")
    report = write(pipe, state, sources, root, now=T0, today=date(2026, 10, 23))
    assert [e["key"] for e in read(root / "v1" / "index.json")["editions"]] == ["2026-10-23", "2026-10-22-m1", "2026-10-22"]
    assert report["left_out"] == ["2026-10-16.json", "2026-10-17 (copy).json", "2026-10-19.json", "2026-10-20.json", "2026-10-21.json"]
    assert "2026-10-21.json left out of the index (ValueError: its date isn't its key's day but '2026-10-22')" in caplog.text
    assert read(folder / "2026-10-21.json")["date"] == "2026-10-22"  # the person's file stays as it is


def test_a_question_names_its_story_only_if_there_is_one():
    q = {"question": "২০২৬ সালে কত?", "options": ["ক", "খ", "গ", "ঘ"], "answer_index": 1, "source_event_id": "ev_1"}
    assert feed_mcq(1, q)["story_id"] == "ev_1"
    assert feed_mcq(1, {**q, "source_event_id": "w0123456789"})["story_id"] is None  # a weekly entry's own id


def test_a_retracted_statement_is_left_out(sources):
    note = {"headline_bn": "শিরোনাম", "what_happened": "ঘটনা", "categories": ["economy"], "key_facts": [],
            "static_gk": [{"statement": "বিশ্বব্যাংক ১৯৪৪ সালে প্রতিষ্ঠিত।"}, {"statement": "আইএমএফের সদর দপ্তর ওয়াশিংটন ডিসিতে।"}]}
    out = feed_story(1, {"event_id": "ev_1", "analysis": note, "links": []}, sources)
    assert out["gk"] == ["আইএমএফের সদর দপ্তর ওয়াশিংটন ডিসিতে।"]


GOOD = {
    "schema": 1, "bases": ["https://bcs.shahriarahmed.net/v1/"], "share_url": "https://t.me/BCSDailyNews",
    "android": {"latest_code": 3, "latest_name": "1.1.0", "min_code": 1, "url": "https://github.com/fr-ost/newspaper-analyzer/releases/latest"},
    "notice": {"id": "2027-01", "title": "ছুটি", "body": "আগামীকাল সংখ্যা আসবে না।", "url": None, "until": "2027-01-05"},
}


def test_app_settings_pass_as_they_are_and_go_into_the_index(make_pipeline, settings, sources, tmp_path):
    app, warnings = checked(GOOD, date(2027, 1, 5))
    assert app == GOOD and warnings == []
    pipe, state = delivered(make_pipeline, settings)
    write(pipe, state, sources, tmp_path / "feed", now=T0, app=app)
    assert read(tmp_path / "feed" / "v1" / "index.json")["app"] == GOOD
    assert "notice" not in checked(GOOD, date(2027, 1, 6))[0]  # over


@pytest.mark.parametrize("part, value", [
    ("bases", ["https://bcs-daily-feed.pages.dev/v1/"]), ("bases", ["https://bcs.shahriarahmed.net/x/../v1/"]), ("bases", 5), ("bases", {"a": 1}),
    ("share_url", "javascript:alert(1)"), ("share_url", 5), ("android", {**GOOD["android"], "min_code": 4}), ("android", {**GOOD["android"], "url": "https://evil.example.com/app.apk"}),
    ("android", {**GOOD["android"], "latest_code": "3"}), ("android", {**GOOD["android"], "latest_code": True, "min_code": 1}), ("android", []), ("notice", {**GOOD["notice"], "until": "soon"}), ("notice", {**GOOD["notice"], "title": "ক" * 61}),
    ("notice", {**GOOD["notice"], "url": "https://t.me/someone_else"}), ("notice", "text"),
])
def test_a_part_that_is_not_valid_is_left_out_alone(part, value):
    app, warnings = checked({**GOOD, part: value}, date(2027, 1, 1))
    assert part not in app and warnings and all(app[k] == GOOD[k] for k in GOOD if k != part)


CASES = json.loads((Path(__file__).parent / "app_settings_cases.json").read_text(encoding="utf-8"))


@pytest.mark.parametrize("rule, name", [(feed_base, "bases"), (update_page, "update"), (own_page, "own")])
def test_only_the_owners_addresses_count(rule, name):
    for url in CASES[name]["good"]:
        assert rule(url) == url
    for url in [*CASES[name]["bad"], "https://ক.com/v1/", "https://[::1]/v1/", "https://bcs.shahriarahmed.net/v1/\n", None, 5]:
        assert rule(url) is None, url


def test_a_broken_settings_file_keeps_what_the_phones_have(tmp_path):
    path = tmp_path / "app.json"
    assert load(path, date(2027, 1, 1), GOOD) == (None, [])
    path.write_text('{"schema": 1, "bases": [', encoding="utf-8")
    app, warnings = load(path, date(2027, 1, 1), GOOD)
    assert app == GOOD and "last valid settings stay" in warnings[0]


def test_only_whole_questions_go_in_and_none_on_a_retracted_statement():
    from app.feed import _valid_mcq

    q = {"question": "সদর দপ্তর কোথায়?", "options": ["রোম", "প্যারিস", "জেনেভা", "ভিয়েনা"], "answer_index": 0, "basis": "gk"}
    assert _valid_mcq(q) and not _valid_mcq({**q, "options": ["রোম", "রোম", "জেনেভা", "ভিয়েনা"]}) and not _valid_mcq({**q, "options": q["options"][:3]})
    bank = {**q, "question": "বাংলাদেশ ব্যাংক কোন সালে প্রতিষ্ঠিত হয়?", "options": ["১৯৭১", "১৯৭২", "১৯৭৩", "১৯৭৪"], "answer_index": 1}
    assert not _valid_mcq(bank) and _valid_mcq({**bank, "basis": "article"})
