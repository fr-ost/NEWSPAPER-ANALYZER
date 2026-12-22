"""Tell the app's users that a new edition is out (Firebase Cloud Messaging).

One notification per delivered edition, to an FCM topic that every app
install subscribes to (``FCM_TOPIC``, default ``daily``); the app then reads
the edition from the public feed (app/feed.py). FCM HTTP v1 API:
https://firebase.google.com/docs/cloud-messaging/send/v1-api

Authentication uses a Firebase service account (the JSON key, in the
FIREBASE_SERVICE_ACCOUNT secret): a JWT signed with its private key is
exchanged at Google's token endpoint for a short-lived access token. Neither
the key nor the token is ever logged; errors carry only Google's status and
message.

``validate_only`` asks FCM to check the message and the credentials without
sending it to anyone: the workflow's ``test-push`` mode uses it.
"""

from __future__ import annotations

import base64
import json
import logging
import re
import time
from datetime import date

import requests
from urllib3.exceptions import MaxRetryError

from .render import BN_MONTHS, bn_num

log = logging.getLogger(__name__)

TOKEN_URL = "https://oauth2.googleapis.com/token"
SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
SEND_URL = "https://fcm.googleapis.com/v1/projects/{project}/messages:send"
TIMEOUT = 30  # seconds per request
MAX_RESPONSE_BYTES = 64 * 1024
RETRIES = 2  # more tries after a network error, 429 or 5xx
# A topic name as FCM accepts it.
TOPIC_RX = re.compile(r"[a-zA-Z0-9\-_.~%]{1,900}")
PROJECT_RX = re.compile(r"[a-z0-9][a-z0-9\-]{4,61}[a-z0-9]")
# One briefing notification at a time: a new one replaces the last (and a
# repeat of the same edition replaces itself).
NOTIFICATION_TAG = "bcs-briefing"
ANDROID_CHANNEL = "daily_briefing"
TTL_SECONDS = 12 * 3600  # undelivered after half a day: the app shows it anyway
TITLE_CHARS = 60
BODY_CHARS = 170


class PushError(Exception):
    """A push that could not be sent; the message never holds a secret."""


def load_service_account(raw: str | None) -> dict:
    """The fields of a Firebase service-account key that signing needs."""
    if not raw or not raw.strip():
        raise PushError("FIREBASE_SERVICE_ACCOUNT is not set")
    try:
        data = json.loads(raw)
    except ValueError:
        raise PushError("FIREBASE_SERVICE_ACCOUNT is not valid JSON (paste the whole key file)") from None
    if not isinstance(data, dict) or data.get("type") != "service_account":
        raise PushError("FIREBASE_SERVICE_ACCOUNT is not a service-account key file")
    missing = [k for k in ("project_id", "client_email", "private_key") if not isinstance(data.get(k), str) or not data[k].strip()]
    if missing:
        raise PushError(f"FIREBASE_SERVICE_ACCOUNT lacks {', '.join(missing)}")
    if not PROJECT_RX.fullmatch(data["project_id"]):
        raise PushError("FIREBASE_SERVICE_ACCOUNT has an unexpected project_id")
    return {
        "project_id": data["project_id"],
        "client_email": data["client_email"],
        "private_key": data["private_key"],
        "private_key_id": data.get("private_key_id") if isinstance(data.get("private_key_id"), str) else None,
    }


def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def signed_jwt(account: dict, now: float | None = None) -> str:
    """An RS256 JWT asking for the FCM scope (Google's service-account flow)."""
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding, rsa

    try:
        key = serialization.load_pem_private_key(account["private_key"].encode("utf-8"), password=None)
    except (ValueError, TypeError):
        raise PushError("The service account's private_key could not be read") from None
    if not isinstance(key, rsa.RSAPrivateKey):
        raise PushError("The service account's private_key is not an RSA key")
    issued = int(now if now is not None else time.time())
    header = {"alg": "RS256", "typ": "JWT", **({"kid": account["private_key_id"]} if account.get("private_key_id") else {})}
    claims = {"iss": account["client_email"], "scope": SCOPE, "aud": TOKEN_URL, "iat": issued, "exp": issued + 3600}
    signing_input = f"{_b64(json.dumps(header, separators=(',', ':')).encode())}.{_b64(json.dumps(claims, separators=(',', ':')).encode())}"
    signature = key.sign(signing_input.encode("ascii"), padding.PKCS1v15(), hashes.SHA256())
    return f"{signing_input}.{_b64(signature)}"


def _read_json(resp: requests.Response) -> dict:
    """The JSON body, read up to MAX_RESPONSE_BYTES."""
    body = b""
    for chunk in resp.iter_content(8192):
        body += chunk
        if len(body) > MAX_RESPONSE_BYTES:
            raise PushError(f"Response from {resp.url.split('?')[0]} is too large")
    try:
        data = json.loads(body.decode("utf-8") or "{}")
    except (UnicodeDecodeError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def _google_error(data: dict) -> str:
    """Google's error status and message (never a secret), shortened."""
    err = data.get("error")
    if isinstance(err, dict):  # FCM: {"error": {"code", "status", "message"}}
        text = f"{err.get('status') or err.get('code') or ''}: {err.get('message') or ''}"
    else:  # token endpoint: {"error": "invalid_grant", "error_description": ...}
        text = f"{err or ''}: {data.get('error_description') or ''}"
    return text.strip(": ")[:300] or "no details"


def _not_sent(exc: requests.RequestException) -> bool:
    """No connection was made (name lookup, refused, proxy, TLS handshake,
    connect timeout), so the request never left. requests wraps these in
    urllib3's MaxRetryError; a failure once it was sent (no reply in time, a
    dropped connection, a cut-off reply) comes as anything else."""
    return isinstance(exc, requests.ConnectTimeout) or (
        isinstance(exc, requests.ConnectionError) and bool(exc.args) and isinstance(exc.args[0], MaxRetryError)
    )


def _post(session: requests.Session, url: str, once: bool = False, **kwargs) -> tuple[int, dict]:
    """POST with bounded retries on network errors, 429 and 5xx. With
    ``once`` (a send: one that got through, repeated, notifies twice), a
    network error is retried only when the request never left."""
    for attempt in range(RETRIES + 1):
        try:
            with session.post(url, timeout=TIMEOUT, stream=True, **kwargs) as resp:
                status, data = resp.status_code, _read_json(resp)
        except requests.RequestException as exc:
            if attempt == RETRIES or (once and not _not_sent(exc)):
                raise PushError(f"Could not reach {url.split('?')[0]}: {type(exc).__name__}") from None
            time.sleep(2 * (attempt + 1))
            continue
        if (status == 429 or status >= 500) and attempt < RETRIES:
            time.sleep(2 * (attempt + 1))
            continue
        return status, data
    raise AssertionError("unreachable")


def access_token(session: requests.Session, account: dict) -> str:
    status, data = _post(
        session, TOKEN_URL, data={"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": signed_jwt(account)}
    )
    token = data.get("access_token")
    if status != 200 or not isinstance(token, str) or not token:
        raise PushError(f"Google refused the service account (HTTP {status}): {_google_error(data)}")
    return token


def _short(text: str, limit: int) -> str:
    text = " ".join(str(text or "").split())
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _day_month(edition: dict) -> str:
    """The edition's day and month in Bengali ("২২ ডিসেম্বর"), as the app writes them."""
    try:
        d = date.fromisoformat(str(edition.get("date")))
    except ValueError:
        return str(edition.get("date_bn") or edition.get("date") or "")
    return f"{bn_num(d.day)} {BN_MONTHS[d.month - 1]}"


def build_message(edition: dict, topic: str) -> dict:
    """The notification for an edition from the feed (app/feed.py), in the
    words the app itself uses for an edition it finds (mobile/lib/core/
    strings.dart: notifTitle, notifBody, notifExtraTitle): the first headline,
    then how much there is to read. A long headline is cut, never the counts."""
    if not TOPIC_RX.fullmatch(topic or ""):
        raise PushError("FCM_TOPIC is not a valid topic name (letters, digits and -_.~% only)")
    stories = [st for st in edition.get("stories") or [] if isinstance(st, dict)] if isinstance(edition.get("stories"), list) else []
    if not stories:
        raise PushError(f"Edition {edition.get('key')} has no stories; nothing to announce")
    extra = edition.get("kind") == "extra"
    title = f"{'অতিরিক্ত আপডেট' if extra else 'বিসিএস দৈনিক ব্রিফিং'} · {_day_month(edition)}"
    counts = f"{bn_num(len(stories))}টি খবর"
    if isinstance(edition.get("mcqs"), list) and edition["mcqs"]:
        counts += f" · {bn_num(len(edition['mcqs']))}টি প্রশ্ন"
    if edition.get("weekly"):
        counts += ", সঙ্গে সাপ্তাহিক রিভিশন"
    headline = _short(stories[0].get("headline") or "", BODY_CHARS - len(counts) - 3)
    body = f"{headline} · {counts}" if headline else counts
    return {
        "topic": topic,
        "notification": {"title": _short(title, TITLE_CHARS), "body": _short(body, BODY_CHARS)},
        # Data values must be strings: the app opens this edition.
        "data": {"edition": str(edition["key"]), "date": str(edition.get("date") or ""), "kind": str(edition.get("kind") or "daily")},
        "android": {
            "priority": "HIGH",
            "ttl": f"{TTL_SECONDS}s",
            "collapse_key": NOTIFICATION_TAG,
            "notification": {"tag": NOTIFICATION_TAG, "channel_id": ANDROID_CHANNEL},
        },
    }


def send(message: dict, account: dict, validate_only: bool = False, session: requests.Session | None = None) -> str:
    """Send (or, with ``validate_only``, only check) one message; returns
    FCM's message name. Raises PushError."""
    session = session or requests.Session()
    token = access_token(session, account)
    url = SEND_URL.format(project=account["project_id"])
    status, data = _post(
        session, url, once=True, json={"validate_only": validate_only, "message": message}, headers={"Authorization": f"Bearer {token}"}
    )
    name = data.get("name")
    if status != 200 or not isinstance(name, str):
        raise PushError(f"FCM refused the message (HTTP {status}): {_google_error(data)}")
    return name
