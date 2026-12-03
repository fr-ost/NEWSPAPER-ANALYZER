"""Subscribers' chat ids and names never reach the (public) state.json."""

import json
from dataclasses import replace

import pytest

from app import __main__ as cli
from app.privacy import Cipher, PrivacyError, masked, merge, split
from app.schedule_gate import record
from app.state import StateLockedError, StateStore, empty_state

from .conftest import NOW, FakeTelegram

TOKEN = "123456:test-telegram-token"
# Made-up ids and names (never real subscribers: this file is public).
IDS = ("900000101", "900000202")
NAMES = ("Rahim Uddin", "Karim Chowdhury")


def people_state() -> dict:
    state = empty_state()
    for cid, name in zip(IDS, NAMES):
        state["subscribers"][cid] = {"chat_id": cid, "name": name, "type": "private", "status": "active", "joined_at": "2026-11-01T00:00:00+00:00"}
    state["editions"]["2026-12-01"] = {
        "date": "2026-12-01",
        "status": "delivered",
        "chunks": [{"index": 0, "text": "x"}],
        "deliveries": {cid: {"status": "done"} for cid in IDS},
        "recipients": 2,
    }
    return state


def assert_no_personal_data(path):
    text = path.read_text(encoding="utf-8")
    for value in IDS + NAMES:
        assert value not in text


def test_cipher_round_trip_and_key_rotation():
    data = b'{"secret": true}'
    by_token = Cipher("", TOKEN).encrypt(data)
    # Adding STATE_KEY later still opens the old file (the bot token is tried too).
    assert Cipher("a-long-random-state-key", TOKEN).decrypt(by_token) == data
    # A new bot token alone can't; listing the old token in STATE_KEY can.
    with pytest.raises(PrivacyError, match="previous value"):
        Cipher("", "999:new-token").decrypt(by_token)
    assert Cipher(TOKEN, "999:new-token").decrypt(by_token) == data
    # Several STATE_KEY values: the first encrypts, all decrypt.
    old = Cipher("old-key-123456", "").encrypt(data)
    rotating = Cipher("new-key-654321, old-key-123456", "")
    assert rotating.decrypt(old) == data
    assert Cipher("new-key-654321", "").decrypt(rotating.encrypt(data)) == data
    with pytest.raises(PrivacyError):
        Cipher("", "")


def test_split_and_merge_are_inverse():
    state = people_state()
    public, private = split(state)
    assert "subscribers" not in public and "deliveries" not in public["editions"]["2026-12-01"]
    assert state["editions"]["2026-12-01"]["deliveries"]  # the caller's state is untouched
    assert merge(public, private) == state


def test_encrypted_store_round_trip(tmp_path):
    path = tmp_path / "state" / "state.json"
    store = StateStore(path, cipher=Cipher("", TOKEN))
    store.save(people_state())
    assert_no_personal_data(path)
    stub = json.loads(path.read_text())["private"]
    assert stub["subscribers"] == 2 and stub["active"] == 2 and stub["file"] == "state.private.enc"
    assert store.private_path.exists()
    for value in IDS + NAMES:
        assert value.encode() not in store.private_path.read_bytes()
    loaded = StateStore(path, cipher=Cipher("", TOKEN)).load()
    assert set(loaded["subscribers"]) == set(IDS)
    assert loaded["editions"]["2026-12-01"]["deliveries"] == {cid: {"status": "done"} for cid in IDS}


def test_unchanged_subscribers_keep_the_same_file(tmp_path):
    path = tmp_path / "state.json"
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())
    store = StateStore(path, cipher=Cipher("", TOKEN))
    state = store.load()
    before = store.private_path.read_bytes()
    state["source_health"]["x"] = {"ok": True}  # a public-only change
    store.save(state)
    assert store.private_path.read_bytes() == before
    state["subscribers"][IDS[0]]["status"] = "inactive"
    store.save(state)
    assert store.private_path.read_bytes() != before
    assert json.loads(path.read_text())["private"]["active"] == 1


def test_plain_state_is_encrypted_on_the_first_save(tmp_path):
    path = tmp_path / "state.json"
    StateStore(path).save(people_state())  # the old, plain format
    assert IDS[0] in path.read_text()
    store = StateStore(path, cipher=Cipher("", TOKEN))
    state = store.load()
    assert set(state["subscribers"]) == set(IDS)
    store.save(state)
    assert_no_personal_data(path)
    assert set(StateStore(path, cipher=Cipher("", TOKEN)).load()["subscribers"]) == set(IDS)


def test_plain_records_next_to_the_encrypted_file_are_merged_never_lost(tmp_path):
    """Plain subscribers next to the encrypted file come from older code (e.g.
    after a revert: an empty list, plus whoever pressed Start meanwhile) or a
    hand edit. Nothing is dropped; per chat id the more recently changed
    record wins."""
    path = tmp_path / "state.json"
    NEW_ID = "900000555"  # long enough never to appear by chance in the stub's hash
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())
    raw = json.loads(path.read_text())
    assert raw["subscribers"] == {}  # older code reads "no subscribers", not "corrupt"
    raw["subscribers"] = {
        NEW_ID: {"chat_id": NEW_ID, "name": "New", "type": "private", "status": "active", "joined_at": "x"},
        IDS[0]: {"chat_id": IDS[0], "name": NAMES[0], "type": "private", "status": "inactive",
                 "joined_at": "2026-11-01T00:00:00+00:00", "left_at": "2026-12-02T00:00:00+00:00"},
    }
    raw["editions"]["2026-12-01"]["deliveries"] = {NEW_ID: {"status": "done"}}
    path.write_text(json.dumps(raw))
    store = StateStore(path, cipher=Cipher("", TOKEN))
    state = store.load()
    assert set(state["subscribers"]) == {NEW_ID, *IDS}
    assert state["subscribers"][IDS[0]]["status"] == "inactive"
    assert set(state["editions"]["2026-12-01"]["deliveries"]) == {NEW_ID, *IDS}
    store.save(state)
    assert_no_personal_data(path)
    assert NEW_ID not in path.read_text()
    again = StateStore(path, cipher=Cipher("", TOKEN)).load()
    assert set(again["subscribers"]) == {NEW_ID, *IDS}


def test_an_empty_plain_list_never_wipes_the_encrypted_one(tmp_path):
    path = tmp_path / "state.json"
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())
    raw = json.loads(path.read_text())
    raw.pop("private")  # e.g. older code rewrote the file without the stub
    path.write_text(json.dumps(raw))
    state = StateStore(path, cipher=Cipher("", TOKEN)).load()
    assert set(state["subscribers"]) == set(IDS)
    # Without the key, a run stops rather than going on with the empty list.
    with pytest.raises(StateLockedError):
        StateStore(path).load()


def test_older_code_reads_the_public_file_as_a_valid_state(tmp_path):
    """validate() is unchanged from before the encryption: the public file
    passes it (no subscribers), so older code never 'starts fresh' over it."""
    from app.state import validate

    path = tmp_path / "state.json"
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())
    data = validate(json.loads(path.read_text()))
    assert data["subscribers"] == {} and "2026-12-01" in data["editions"]


def test_a_file_under_an_older_key_is_re_encrypted_with_the_current_one(tmp_path):
    path = tmp_path / "state.json"
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())  # bot-token key
    old = (tmp_path / "state.private.enc").read_bytes()
    store = StateStore(path, cipher=Cipher("a-long-random-state-key-1234", TOKEN))
    store.save(store.load())  # nothing changed, but the key did
    assert (tmp_path / "state.private.enc").read_bytes() != old
    # The old token is no longer needed.
    assert set(StateStore(path, cipher=Cipher("a-long-random-state-key-1234", "")).load()["subscribers"]) == set(IDS)
    # And an unchanged file under the current key is left as it is.
    current = (tmp_path / "state.private.enc").read_bytes()
    store = StateStore(path, cipher=Cipher("a-long-random-state-key-1234", ""))
    store.save(store.load())
    assert (tmp_path / "state.private.enc").read_bytes() == current


def test_state_key_values_split_on_commas_only_and_weak_keys_warn():
    data = b"x"
    token = Cipher("correct horse battery staple", "").encrypt(data)
    with pytest.raises(PrivacyError):
        Cipher("correct", "").decrypt(token)  # a passphrase with spaces is one key
    assert Cipher("other-key-value-123456\ncorrect horse battery staple", "").decrypt(token) == data
    assert Cipher("", TOKEN).warnings and "STATE_KEY is not set" in Cipher("", TOKEN).warnings[0]
    assert Cipher("short-key", "").warnings
    assert Cipher("a-long-random-state-key-1234", TOKEN).warnings == []


def test_a_failed_failure_notice_logs_no_name(make_pipeline, settings):
    from app.telegram_delivery import TelegramError

    class Failing(FakeTelegram):
        def send_message(self, chat_id, text):
            if text.startswith("⚠️") or "পাঠানো যায়নি" in text:
                raise TelegramError("Telegram server error 502: Bad Gateway")
            return super().send_message(chat_id, text)

    pipe = make_pipeline(telegram=Failing(subscribers=0))
    pipe.state["subscribers"] = people_state()["subscribers"]
    edition = {"date": "2026-12-02", "status": "building"}
    from datetime import date

    pipe._fail(edition, date(2026, 12, 2), "no_sources", 0)
    text = " ".join(pipe.errors)
    assert "Could not send failure notice" in text
    for value in IDS + NAMES:
        assert value not in text


@pytest.mark.parametrize("problem", ["missing", "wrong-key", "no-cipher", "garbage"])
def test_unreadable_encrypted_file_stops_the_run_and_overwrites_nothing(tmp_path, problem):
    path = tmp_path / "state.json"
    store = StateStore(path, cipher=Cipher("", TOKEN))
    store.save(people_state())
    if problem == "missing":
        store.private_path.unlink()
    if problem == "garbage":
        store.private_path.write_bytes(b"not a fernet token")
    before = path.read_bytes()
    cipher = {"wrong-key": Cipher("", "999:other-token"), "no-cipher": None}.get(problem, Cipher("", TOKEN))
    with pytest.raises(StateLockedError):
        StateStore(path, cipher=cipher).load()
    assert path.read_bytes() == before


def test_missing_state_file_with_an_encrypted_file_does_not_start_over(tmp_path):
    path = tmp_path / "state.json"
    store = StateStore(path, cipher=Cipher("", TOKEN))
    store.save(people_state())
    path.unlink()
    store.backup_path.unlink(missing_ok=True)
    with pytest.raises(StateLockedError):
        StateStore(path, cipher=Cipher("", TOKEN)).load()


def test_gate_bookkeeping_keeps_the_encrypted_file(settings):
    store = StateStore(settings.state_path, cipher=Cipher("", TOKEN))
    store.save(people_state())
    before = store.private_path.read_bytes()
    record(settings, NOW, "success", False, 5)
    assert store.private_path.read_bytes() == before
    assert_no_personal_data(settings.state_path)
    state = StateStore(settings.state_path, cipher=Cipher("", TOKEN)).load()
    assert set(state["subscribers"]) == set(IDS) and state["schedule"]["days"]


def test_masked_names_for_public_logs():
    assert masked({"name": "Rahim", "chat_id": "900000572"}) == "R… #572"
    assert masked({"name": "", "chat_id": ""}) == "?…"


def test_settings_read_and_redact_the_state_key(env_vars):
    from app.config import load_settings

    s = load_settings(env={**env_vars, "STATE_KEY": "first-key-123, second-key-456", "BCS_ENCRYPT_PRIVATE": "1"})
    assert s.secrets.encrypt_private is True
    assert s.secrets.redact("x first-key-123 y second-key-456") == "x *** y ***"
    phrase = load_settings(env={**env_vars, "STATE_KEY": "correct horse battery staple"})
    assert phrase.secrets.redact("key: correct horse battery staple; correct answer") == "key: ***; correct answer"
    assert load_settings(env=env_vars).secrets.encrypt_private is False


def test_delivery_with_encryption_leaves_no_personal_data(make_pipeline, settings, monkeypatch):
    """A full scheduled delivery through the encrypted store."""
    from datetime import date

    s = replace(settings, secrets=replace(settings.secrets, encrypt_private=True))
    store = StateStore(s.state_path, cipher=cli.state_cipher(s))
    tg = FakeTelegram(subscribers=2)
    result = make_pipeline(telegram=tg, store=store).run(now=NOW, edition_date=date(2026, 10, 23))
    assert result.outcome == "delivered" and tg.sent
    text = s.state_path.read_text(encoding="utf-8")
    state = StateStore(s.state_path, cipher=cli.state_cipher(s)).load()
    assert len(state["subscribers"]) == 2
    for cid, sub in state["subscribers"].items():
        assert f'"{cid}"' not in text and sub["name"] not in text
    assert any(ed.get("deliveries") for ed in state["editions"].values())


def test_dry_runs_and_local_runs_keep_one_plain_file(settings):
    assert cli.state_cipher(settings) is None


def test_an_old_bot_token_in_state_key_never_encrypts():
    """After a (possibly leaked) token is changed, listing it in STATE_KEY opens
    the old file, but new files are encrypted with another key."""
    old = "123456789:" + "A" * 35  # the real shape: bot id, colon, 35 characters
    new = "987654321:" + "B" * 35
    before = Cipher("", old).encrypt(b"x")
    after_change = Cipher(old, new)
    assert after_change.decrypt(before) == b"x"
    token = after_change.encrypt(b"y")
    with pytest.raises(PrivacyError):
        Cipher(old, "").decrypt(token)  # the leaked token can't open new files
    assert Cipher("", new).decrypt(token) == b"y"
    assert any("value 1 looks like a bot token" in w for w in after_change.warnings)
    assert any("lists only old bot tokens" in w for w in after_change.warnings)
    # With a random value first, that value encrypts.
    token = Cipher("a-long-random-state-key-1234," + old, new).encrypt(b"z")
    assert Cipher("a-long-random-state-key-1234", "").decrypt(token) == b"z"
    # Nothing else to encrypt with: refuse rather than use the old token.
    with pytest.raises(PrivacyError, match="only old bot tokens"):
        Cipher(old, "")


def test_a_passphrase_with_a_colon_is_not_taken_for_a_bot_token():
    old_key = "a-long-random-state-key-1234"
    file = Cipher(old_key, "").encrypt(b"x")
    rotating = Cipher("20261203:my-new-subscriber-list-key," + old_key, "")
    assert rotating.decrypt(file) == b"x" and not rotating.warnings
    assert Cipher("20261203:my-new-subscriber-list-key", "").decrypt(rotating.encrypt(b"y")) == b"y"


def test_unfinished_delivery_records_keep_all_progress(tmp_path):
    path = tmp_path / "state.json"
    a, b = IDS
    encrypted, plain = people_state(), people_state()
    encrypted["editions"]["2026-12-01"]["deliveries"] = {a: {"status": "pending", "sent": {"0": 1001}, "attempts": 1, "pdf_message_id": 7}}
    plain["editions"]["2026-12-01"]["deliveries"] = {a: {"status": "pending", "sent": {"1": 1002}, "attempts": 0}}
    _plain_next_to_encrypted(path, encrypted, plain)
    record = StateStore(path, cipher=Cipher("", TOKEN)).load()["editions"]["2026-12-01"]["deliveries"][a]
    assert record == {"status": "pending", "sent": {"0": 1001, "1": 1002}, "attempts": 1, "pdf_message_id": 7}


def test_status_shows_whether_the_file_is_under_the_current_key(tmp_path):
    path = tmp_path / "state.json"
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())
    store = StateStore(path, cipher=Cipher("", TOKEN))
    store.load()
    assert store.key_current is True
    store = StateStore(path, cipher=Cipher("a-long-random-state-key-1234", TOKEN))
    store.load()
    assert store.key_current is False
    plain = StateStore(tmp_path / "plain.json")
    plain.save(people_state())
    plain.load()
    assert plain.key_current is None

def _plain_next_to_encrypted(path, encrypted: dict, plain: dict) -> None:
    StateStore(path, cipher=Cipher("", TOKEN)).save(encrypted)
    StateStore(path).save(plain)  # e.g. an old state.json restored next to the encrypted file


def test_a_stale_plain_list_never_brings_back_someone_who_left(tmp_path):
    """Per chat id the record changed last wins, whichever side it is on."""
    path = tmp_path / "state.json"
    a, b = IDS
    current = people_state()
    current["subscribers"][a].update(status="inactive", left_at="2026-12-06T00:00:00+00:00", left_reason="/stop")
    stale = people_state()  # a snapshot from before A left...
    stale["subscribers"][b].update(status="inactive", left_at="2026-12-07T00:00:00+00:00", left_reason="/stop")  # ...but B left later
    _plain_next_to_encrypted(path, current, stale)
    subs = StateStore(path, cipher=Cipher("", TOKEN)).load()["subscribers"]
    assert subs[a]["status"] == "inactive" and subs[a]["left_at"].startswith("2026-12-06")
    assert subs[b]["status"] == "inactive"
    # Joining again counts as a change too.
    rejoined = people_state()
    rejoined["subscribers"][a].update(joined_at="2026-12-08T00:00:00+00:00")
    _plain_next_to_encrypted(path, current, rejoined)
    assert StateStore(path, cipher=Cipher("", TOKEN)).load()["subscribers"][a]["status"] == "active"


def test_merged_delivery_records_never_resend(tmp_path):
    path = tmp_path / "state.json"
    a, b = IDS
    encrypted, plain = people_state(), people_state()
    encrypted["editions"]["2026-12-01"]["deliveries"] = {a: {"status": "done"}, b: {"status": "pending"}}
    plain["editions"]["2026-12-01"]["deliveries"] = {a: {"status": "pending"}, b: {"status": "done"}}
    _plain_next_to_encrypted(path, encrypted, plain)
    deliveries = StateStore(path, cipher=Cipher("", TOKEN)).load()["editions"]["2026-12-01"]["deliveries"]
    assert deliveries == {a: {"status": "done"}, b: {"status": "done"}}


def test_the_older_key_warning_lasts_until_a_saved_run(tmp_path, caplog):
    """The load-time warning says the file is still under the old key; only a
    save re-encrypts it (and says so). A run that never saves (status) leaves
    it as it was, so the warning stays until a later run."""
    import logging

    path = tmp_path / "state.json"
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())
    before = (tmp_path / "state.private.enc").read_bytes()
    rotated = Cipher("a-long-random-state-key-1234", TOKEN)
    with caplog.at_level(logging.INFO, logger="app.state"):
        StateStore(path, cipher=rotated).load()  # e.g. a status run
    assert "still encrypted with an older key" in caplog.text and "re-encrypted" not in caplog.text
    assert (tmp_path / "state.private.enc").read_bytes() == before
    caplog.clear()
    with caplog.at_level(logging.INFO, logger="app.state"):
        store = StateStore(path, cipher=rotated)
        store.save(store.load())
    assert "re-encrypted with the current key" in caplog.text
    caplog.clear()
    with caplog.at_level(logging.INFO, logger="app.state"):
        StateStore(path, cipher=rotated).load()
    assert "older key" not in caplog.text


def test_status_reports_the_subscriber_file_key(settings, capsys):
    s = replace(settings, secrets=replace(settings.secrets, encrypt_private=True))
    StateStore(s.state_path, cipher=cli.state_cipher(s)).save(people_state())
    capsys.readouterr()
    assert cli.cmd_status(s, None) == 0
    out = capsys.readouterr().out
    assert '"subscriber_file": "encrypted with the current key"' in out and '"active_subscribers": 2' in out
    assert all(value not in out for value in IDS + NAMES)
