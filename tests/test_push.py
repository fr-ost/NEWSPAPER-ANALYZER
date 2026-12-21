"""App push notifications (app/push.py): Google's service-account flow and
FCM HTTP v1, every request faked. No test reaches Google."""

import base64
import json

import pytest
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa

from app import push as push_mod
from app.__main__ import main
from app.push import SCOPE, TOKEN_URL, PushError, build_message, load_service_account, send, signed_jwt

KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
PEM = KEY.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
ACCOUNT_JSON = json.dumps({
    "type": "service_account",
    "project_id": "bcs-daily-test",
    "private_key_id": "kid123",
    "private_key": PEM,
    "client_email": "push@bcs-daily-test.iam.gserviceaccount.com",
    "token_uri": "https://oauth2.googleapis.com/token",
})
ACCESS_TOKEN = "ya29.secret-access-token-value"

EDITION = {
    "key": "2026-12-22",
    "date": "2026-12-22",
    "date_bn": "২২ ডিসেম্বর ২০২৬",
    "kind": "daily",
    "stories": [{"headline": "প্রথম খবরের শিরোনাম"}, {"headline": "দ্বিতীয়"}, {"headline": "তৃতীয়"}, {"headline": "৪"}, {"headline": "৫"}],
    "mcqs": [{}, {}, {}],
    "weekly": None,
}


def _unb64(part: str) -> bytes:
    return base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))


class FakeResponse:
    def __init__(self, status: int, body: object, url: str):
        self.status_code = status
        self.url = url
        self._body = body if isinstance(body, bytes) else json.dumps(body).encode()

    def iter_content(self, size):
        for i in range(0, len(self._body), size):
            yield self._body[i:i + size]

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class FakeSession:
    """Answers the token endpoint, then FCM, from ``replies`` (in order)."""

    def __init__(self, *replies):
        self.replies = list(replies)
        self.calls = []

    def post(self, url, timeout=None, stream=None, **kwargs):
        assert timeout and stream
        self.calls.append((url, kwargs))
        status, body = self.replies.pop(0)
        if isinstance(body, Exception):
            raise body
        return FakeResponse(status, body, url)


def ok_session():
    return FakeSession((200, {"access_token": ACCESS_TOKEN, "expires_in": 3599}), (200, {"name": "projects/bcs-daily-test/messages/0:123"}))


@pytest.fixture(autouse=True)
def _no_sleep(monkeypatch):
    monkeypatch.setattr(push_mod.time, "sleep", lambda s: None)


def test_the_jwt_is_signed_with_the_service_account_key():
    token = signed_jwt(load_service_account(ACCOUNT_JSON), now=1_800_000_000)
    head, claims, sig = token.split(".")
    KEY.public_key().verify(_unb64(sig), f"{head}.{claims}".encode(), padding.PKCS1v15(), hashes.SHA256())  # raises if wrong
    assert json.loads(_unb64(head)) == {"alg": "RS256", "typ": "JWT", "kid": "kid123"}
    assert json.loads(_unb64(claims)) == {
        "iss": "push@bcs-daily-test.iam.gserviceaccount.com", "scope": SCOPE, "aud": TOKEN_URL, "iat": 1_800_000_000, "exp": 1_800_003_600,
    }


def test_send_gets_a_token_then_posts_the_message():
    session = ok_session()
    message = build_message(EDITION, "daily")
    assert send(message, load_service_account(ACCOUNT_JSON), validate_only=True, session=session) == "projects/bcs-daily-test/messages/0:123"
    (token_url, token_req), (send_url, send_req) = session.calls
    assert token_url == TOKEN_URL and token_req["data"]["grant_type"] == "urn:ietf:params:oauth:grant-type:jwt-bearer"
    assert token_req["data"]["assertion"].count(".") == 2
    assert send_url == "https://fcm.googleapis.com/v1/projects/bcs-daily-test/messages:send"
    assert send_req["headers"] == {"Authorization": f"Bearer {ACCESS_TOKEN}"}
    assert send_req["json"] == {"validate_only": True, "message": message}


def test_the_message_announces_the_edition():
    m = build_message({**EDITION, "weekly": {"items": []}}, "daily")
    assert m["topic"] == "daily"
    assert m["notification"]["title"] == "📰 বিসিএস দৈনিক ব্রিফিং — ২২ ডিসেম্বর ২০২৬"
    assert m["notification"]["body"] == "৫টি খবর · ৩টি MCQ · সাপ্তাহিক রিভিশন — প্রথম খবরের শিরোনাম"
    assert m["data"] == {"edition": "2026-12-22", "date": "2026-12-22", "kind": "daily"}
    assert all(isinstance(v, str) for v in m["data"].values())  # FCM data values are strings
    assert m["android"]["priority"] == "HIGH" and m["android"]["ttl"] == "43200s"
    assert m["android"]["notification"]["tag"] == m["android"]["collapse_key"]  # a newer briefing replaces the last
    long = build_message({**EDITION, "kind": "extra", "stories": [{"headline": "শব্দ " * 200}]}, "daily")
    assert long["notification"]["title"].startswith("🔄 অতিরিক্ত আপডেট")
    assert len(long["notification"]["body"]) <= push_mod.BODY_CHARS and long["notification"]["body"].endswith("…")


def test_no_message_for_an_empty_edition_or_a_bad_topic():
    with pytest.raises(PushError, match="no stories"):
        build_message({**EDITION, "stories": []}, "daily")
    for topic in ("", "daily news", "/topics/daily", "x" * 901):
        with pytest.raises(PushError, match="FCM_TOPIC"):
            build_message(EDITION, topic)


@pytest.mark.parametrize("raw, problem", [
    ("", "not set"),
    ("{not json", "not valid JSON"),
    (json.dumps({"type": "authorized_user"}), "not a service-account"),
    (json.dumps({"type": "service_account", "project_id": "bcs-daily-test"}), "lacks client_email, private_key"),
    (json.dumps({"type": "service_account", "project_id": "../evil", "client_email": "a@b", "private_key": "x"}), "project_id"),
])
def test_bad_service_account_keys_are_refused(raw, problem):
    with pytest.raises(PushError, match=problem):
        load_service_account(raw)


def test_an_unreadable_private_key_is_refused_without_echoing_it():
    raw = json.dumps({**json.loads(ACCOUNT_JSON), "private_key": "-----BEGIN PRIVATE KEY-----\nSECRETGARBAGE\n-----END PRIVATE KEY-----\n"})
    with pytest.raises(PushError) as err:
        signed_jwt(load_service_account(raw))
    assert "SECRETGARBAGE" not in str(err.value)


def test_refusals_carry_google_status_never_a_secret():
    account = load_service_account(ACCOUNT_JSON)
    bad_grant = FakeSession((400, {"error": "invalid_grant", "error_description": "Invalid JWT Signature."}))
    with pytest.raises(PushError) as grant_err:
        send(build_message(EDITION, "daily"), account, session=bad_grant)
    assert "invalid_grant: Invalid JWT Signature." in str(grant_err.value) and "HTTP 400" in str(grant_err.value)
    denied = FakeSession((200, {"access_token": ACCESS_TOKEN}), (403, {"error": {"code": 403, "status": "PERMISSION_DENIED", "message": "No permission"}}))
    with pytest.raises(PushError) as denied_err:
        send(build_message(EDITION, "daily"), account, session=denied)
    assert "PERMISSION_DENIED: No permission" in str(denied_err.value)
    for err in (grant_err.value, denied_err.value):
        assert ACCESS_TOKEN not in str(err) and "PRIVATE KEY" not in str(err) and "assertion" not in str(err)


def test_busy_or_unreachable_google_is_retried_a_bounded_number_of_times():
    import requests

    account = load_service_account(ACCOUNT_JSON)
    session = FakeSession(
        (200, {"access_token": ACCESS_TOKEN}),
        (503, {"error": {"status": "UNAVAILABLE"}}),
        (0, requests.ConnectionError("reset")),
        (200, {"name": "projects/bcs-daily-test/messages/1"}),
    )
    assert send(build_message(EDITION, "daily"), account, session=session) == "projects/bcs-daily-test/messages/1"
    always_busy = FakeSession((200, {"access_token": ACCESS_TOKEN}), *[(503, {"error": {"status": "UNAVAILABLE"}})] * 3)
    with pytest.raises(PushError, match="UNAVAILABLE"):
        send(build_message(EDITION, "daily"), account, session=always_busy)
    assert len(always_busy.calls) == 1 + 1 + push_mod.RETRIES


def test_an_oversized_response_is_not_read_whole():
    session = FakeSession((200, b"x" * (push_mod.MAX_RESPONSE_BYTES + 10)))
    with pytest.raises(PushError, match="too large"):
        send(build_message(EDITION, "daily"), load_service_account(ACCOUNT_JSON), session=session)


# ---------------------------------------------------------------- the CLI


def cli_env(monkeypatch, tmp_path, result=None, account=ACCOUNT_JSON):
    monkeypatch.setenv("BCS_STATE_PATH", str(tmp_path / "state" / "state.json"))
    monkeypatch.setenv("BCS_OUTPUT_DIR", str(tmp_path / "out"))
    monkeypatch.delenv("FCM_TOPIC", raising=False)
    if account is None:
        monkeypatch.delenv("FIREBASE_SERVICE_ACCOUNT", raising=False)
    else:
        monkeypatch.setenv("FIREBASE_SERVICE_ACCOUNT", account)
    if result is not None:
        (tmp_path / "out").mkdir(exist_ok=True)
        (tmp_path / "out" / "run-result.json").write_text(json.dumps(result), encoding="utf-8")
    editions = tmp_path / "feed" / "v1" / "editions"
    editions.mkdir(parents=True, exist_ok=True)
    (editions / "2026-12-22.json").write_text(json.dumps(EDITION), encoding="utf-8")
    (tmp_path / "feed" / "v1" / "latest.json").write_text(json.dumps(EDITION), encoding="utf-8")
    sent = []
    monkeypatch.setattr("app.__main__.send", lambda message, account, validate_only=False: sent.append((message, validate_only)) or "projects/p/messages/9")
    return sent


DELIVERED = {"outcome": "delivered", "edition_date": "2026-12-22", "stories": 5, "dry_run": False}


def test_cli_push_sends_once_for_the_edition_this_run_delivered(monkeypatch, tmp_path, capsys):
    sent = cli_env(monkeypatch, tmp_path, DELIVERED)
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 0
    assert [(m["data"]["edition"], v) for m, v in sent] == [("2026-12-22", False)]
    out = capsys.readouterr().out
    assert "App push sent: edition 2026-12-22 to topic 'daily'" in out and "PRIVATE KEY" not in out


@pytest.mark.parametrize("result", [
    {**DELIVERED, "outcome": "already_delivered"},
    {**DELIVERED, "outcome": "prepared"},
    {**DELIVERED, "dry_run": True},
    {**DELIVERED, "stories": 0},
    None,  # no result file
])
def test_cli_push_sends_nothing_unless_this_run_delivered(monkeypatch, tmp_path, capsys, result):
    sent = cli_env(monkeypatch, tmp_path, result)
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 0
    assert sent == [] and "No app push" in capsys.readouterr().out


def test_cli_push_refuses_an_odd_edition_key_or_a_missing_feed(monkeypatch, tmp_path, capsys):
    odd = cli_env(monkeypatch, tmp_path, {**DELIVERED, "edition_date": "../../secrets"})
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 1
    missing = cli_env(monkeypatch, tmp_path, {**DELIVERED, "edition_date": "2026-12-23"})  # the feed step did not write it
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 1
    assert odd == [] and missing == [] and capsys.readouterr().out.count("nothing sent") == 2


def test_cli_push_survives_damaged_result_and_edition_files(monkeypatch, tmp_path, capsys):
    sent = cli_env(monkeypatch, tmp_path, None)
    (tmp_path / "out").mkdir(exist_ok=True)
    (tmp_path / "out" / "run-result.json").write_text("[1, 2]", encoding="utf-8")  # not an object
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 0
    (tmp_path / "out" / "run-result.json").write_text(json.dumps(DELIVERED), encoding="utf-8")
    (tmp_path / "feed" / "v1" / "editions" / "2026-12-22.json").write_text('["not", "an", "edition"]', encoding="utf-8")
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 1
    assert sent == [] and "could not be read" in capsys.readouterr().out


def test_cli_push_without_credentials_is_skipped_and_test_push_fails(monkeypatch, tmp_path, capsys):
    sent = cli_env(monkeypatch, tmp_path, DELIVERED, account=None)
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 0
    assert main(["push", "--validate-only", "--dir", str(tmp_path / "feed")]) == 3
    assert sent == [] and "FIREBASE_SERVICE_ACCOUNT secret is not set" in capsys.readouterr().out


def test_cli_test_push_validates_the_latest_edition_only(monkeypatch, tmp_path, capsys):
    sent = cli_env(monkeypatch, tmp_path, None)
    monkeypatch.setenv("FCM_TOPIC", "test-devices")
    assert main(["push", "--validate-only", "--dir", str(tmp_path / "feed")]) == 0
    assert [(m["topic"], v) for m, v in sent] == [("test-devices", True)]
    assert "validate only: nothing was sent" in capsys.readouterr().out


def test_cli_push_reports_a_refusal_as_a_failure(monkeypatch, tmp_path, capsys):
    cli_env(monkeypatch, tmp_path, DELIVERED)

    def refuse(message, account, validate_only=False):
        raise PushError("FCM refused the message (HTTP 404): NOT_FOUND: Requested entity was not found.")

    monkeypatch.setattr("app.__main__.send", refuse)
    assert main(["push", "--dir", str(tmp_path / "feed")]) == 1
    assert "::error title=App push::FCM refused the message (HTTP 404)" in capsys.readouterr().out
