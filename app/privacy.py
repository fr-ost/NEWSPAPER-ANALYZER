"""Keeping subscribers' personal data out of a public repository.

The workflow commits ``state/state.json`` after every run, and the repository
may be public (its Actions minutes are then free). The parts of the state that
identify people are therefore written to a separate file next to it,
``state.private.enc``, encrypted with Fernet (AES-128-CBC with an HMAC-SHA256
tag, from the ``cryptography`` package):

- the subscriber list (Telegram chat ids, first names, join dates);
- each edition's delivery records, which are keyed by chat id.

``state.json`` keeps only a stub (counts and the encrypted file's SHA-256), so
a missing or unreadable file stops the run instead of silently starting over
with no subscribers. Nothing is encrypted unless ``BCS_ENCRYPT_PRIVATE`` is set
(the workflow sets it, and commits both files together); without it the state
stays a single plain file, as before.

Keys: the ``STATE_KEY`` secret or, when that isn't set, ``TELE_BOT_TOKEN``
(the run log warns about that: whoever ever gets the token could decrypt every
committed copy). ``STATE_KEY`` may hold several values separated by commas or
new lines: the first encrypts, and every value (as a state key and as an old
bot token) plus the current bot token is tried for decrypting. A file that was
not encrypted with the first key is re-encrypted on the next run that saves
the state (the log says so). So:

- add STATE_KEY later: the next run that saves re-encrypts the file with it;
- change the bot token: first add the old token after the current STATE_KEY
  ("<STATE_KEY>,<OLD token>"), or, while STATE_KEY isn't set, set it to
  "<new long random value>,<OLD token>". A value shaped like a bot token is
  only ever used to decrypt, never to encrypt;
- change STATE_KEY: put the new value first and keep the old one after it
  until a ``status`` run, started after a run that saved the state, reports
  the file as "encrypted with the current key".

GitHub secrets can't be read back: keep a copy of STATE_KEY elsewhere, since
without it the encrypted list can't be opened.

Keys are stretched with scrypt, so a short STATE_KEY can't be guessed quickly
from the public file; still, use a long random value (the log warns below 20
characters).
"""

from __future__ import annotations

import base64
import hashlib
import json
import re

FORMAT_VERSION = 1
SCRYPT = {"n": 2**14, "r": 8, "p": 1}
MIN_STATE_KEY_LENGTH = 20
# What a Telegram bot token looks like (the bot's id, a colon, 35 characters),
# to recognise an old token listed in STATE_KEY.
_BOT_TOKEN = re.compile(r"\d{6,12}:[A-Za-z0-9_-]{35}")


class PrivacyError(Exception):
    """The private part of the state can't be encrypted or decrypted."""


def _derive(purpose: str, secret: str) -> bytes:
    raw = hashlib.scrypt(secret.encode("utf-8"), salt=f"bcs-newspaper/{purpose}/v1".encode("ascii"), dklen=32, **SCRYPT)
    return base64.urlsafe_b64encode(raw)


class Cipher:
    """Fernet with key rotation (see the module docstring)."""

    def __init__(self, state_key: str = "", bot_token: str = ""):
        from cryptography.fernet import Fernet, MultiFernet

        # Commas or new lines only: a passphrase with spaces stays one key.
        listed = [v.strip() for v in re.split(r"[,\n]+", state_key or "") if v.strip()]
        # An old bot token listed in STATE_KEY (to open a file written before a
        # token change) only ever decrypts: a token may have been changed
        # because it leaked, so it must never become the encrypting key.
        old_tokens = [v for v in listed if _BOT_TOKEN.fullmatch(v)]
        values = [v for v in listed if v not in old_tokens]
        if old_tokens and not values and not bot_token:
            raise PrivacyError(
                "STATE_KEY lists only old bot tokens and TELE_BOT_TOKEN is not set, so there is no key to encrypt the "
                "subscriber file with. Put a long random value first in STATE_KEY."
            )
        keys: list[bytes] = []
        for value in values:
            keys += [_derive("state-key", value), _derive("bot-token", value)]
        if bot_token:
            keys.append(_derive("bot-token", bot_token))
        for value in old_tokens:
            keys += [_derive("bot-token", value), _derive("state-key", value)]
        keys = list(dict.fromkeys(keys))
        if not keys:
            raise PrivacyError("No key for the encrypted subscriber file: set the STATE_KEY secret (or TELE_BOT_TOKEN).")
        self._primary = Fernet(keys[0])
        self._fernet = MultiFernet([Fernet(k) for k in keys])
        self.key_source = "STATE_KEY" if values else "TELE_BOT_TOKEN"
        self.warnings: list[str] = [
            f"STATE_KEY value {i} looks like a bot token, so it is only used to decrypt older files, never to encrypt."
            for i, v in enumerate(listed, start=1) if v in old_tokens
        ]
        if not values:
            lead = "STATE_KEY lists only old bot tokens" if old_tokens else "STATE_KEY is not set"
            self.warnings.append(
                f"{lead}, so the subscriber file is encrypted with a key derived from the bot token: anyone "
                "who ever gets the token could decrypt every committed copy, and changing the token later needs it "
                "listed in STATE_KEY. Put a long random value first in STATE_KEY."
            )
        elif len(values[0]) < MIN_STATE_KEY_LENGTH:
            self.warnings.append(f"STATE_KEY is shorter than {MIN_STATE_KEY_LENGTH} characters; use a long random value.")

    def is_current(self, token: bytes) -> bool:
        """Whether ``token`` was encrypted with the first (current) key."""
        from cryptography.fernet import InvalidToken

        try:
            self._primary.decrypt(token)
            return True
        except InvalidToken:
            return False

    def encrypt(self, data: bytes) -> bytes:
        return self._fernet.encrypt(data)

    def decrypt(self, token: bytes) -> bytes:
        from cryptography.fernet import InvalidToken

        try:
            return self._fernet.decrypt(token)
        except InvalidToken as exc:
            raise PrivacyError(
                "The encrypted subscriber file can't be decrypted with the configured keys. If TELE_BOT_TOKEN "
                "or STATE_KEY was changed, set the STATE_KEY secret to a new long random value followed by the "
                "previous token or key, separated by a comma ('<new random value>,<previous value>'). Nothing "
                "was overwritten."
            ) from exc


def canonical(data: dict) -> bytes:
    return json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def split(state: dict) -> tuple[dict, dict]:
    """(public state, private part). ``state`` itself is not changed."""
    public = dict(state)
    public.pop("private", None)
    private = {"v": FORMAT_VERSION, "subscribers": public.pop("subscribers", None) or {}, "deliveries": {}}
    editions = {}
    for key, edition in (state.get("editions") or {}).items():
        if isinstance(edition, dict) and "deliveries" in edition:
            edition = dict(edition)
            private["deliveries"][key] = edition.pop("deliveries")
        editions[key] = edition
    public["editions"] = editions
    return public, private


def merge(public: dict, private: dict) -> dict:
    """The full state from its public and private parts."""
    if not isinstance(private, dict) or private.get("v") != FORMAT_VERSION:
        raise PrivacyError(f"Unknown encrypted subscriber file format {private.get('v') if isinstance(private, dict) else None!r}")
    state = dict(public)
    state.pop("private", None)
    state["subscribers"] = private.get("subscribers") if isinstance(private.get("subscribers"), dict) else {}
    deliveries = private.get("deliveries") if isinstance(private.get("deliveries"), dict) else {}
    editions = state.get("editions")
    if isinstance(editions, dict):
        state["editions"] = {
            key: ({**ed, "deliveries": deliveries[key]} if isinstance(ed, dict) and key in deliveries else ed) for key, ed in editions.items()
        }
    return state


def stub(private: dict, token: bytes, filename: str) -> dict:
    """What state.json says about the encrypted file (no personal data)."""
    subs = private.get("subscribers") or {}
    return {
        "file": filename,
        "v": FORMAT_VERSION,
        "subscribers": len(subs),
        "active": sum(1 for s in subs.values() if isinstance(s, dict) and s.get("status") == "active"),
        "sha256": hashlib.sha256(token).hexdigest(),
    }


def masked(sub: dict) -> str:
    """A subscriber as shown in (public) logs: first letter of the name and the
    last three digits of the chat id, e.g. ``R… #101``."""
    name = str(sub.get("name") or "?").strip() or "?"
    chat = str(sub.get("chat_id") or "")
    return f"{name[0]}… #{chat[-3:]}" if chat else f"{name[0]}…"
