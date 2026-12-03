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
IDS = ("1033339929", "1679140572")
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


def test_plain_subscribers_win_over_a_stale_encrypted_file(tmp_path):
    """A run without encryption (e.g. a local run) wrote plain subscribers
    after the encrypted file: the plain copy is newer and is used."""
    path = tmp_path / "state.json"
    StateStore(path, cipher=Cipher("", TOKEN)).save(people_state())
    newer = people_state()
    newer["subscribers"]["555"] = {"chat_id": "555", "name": "New", "type": "private", "status": "active", "joined_at": "x"}
    StateStore(path).save(newer)
    state = StateStore(path, cipher=Cipher("", TOKEN)).load()
    assert "555" in state["subscribers"]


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
    assert masked({"name": "Shahriar", "chat_id": "1679140572"}) == "S… #572"
    assert masked({"name": "", "chat_id": ""}) == "?…"


def test_settings_read_and_redact_the_state_key(env_vars):
    from app.config import load_settings

    s = load_settings(env={**env_vars, "STATE_KEY": "first-key-123, second-key-456", "BCS_ENCRYPT_PRIVATE": "1"})
    assert s.secrets.encrypt_private is True
    assert s.secrets.redact("x first-key-123 y second-key-456") == "x *** y ***"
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
