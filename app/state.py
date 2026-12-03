"""Versioned JSON state with atomic writes, validation and migration.

The state file is committed to the repository by the workflow, so it is the
memory between runs: what was seen, analysed, selected and delivered. Writes
are atomic (temp file + fsync + rename) and the previous good version is kept
as ``.bak`` for recovery within a run/host.

With a cipher (the workflow sets BCS_ENCRYPT_PRIVATE), the subscriber list and
the per-edition delivery records are kept in ``<name>.private.enc`` next to
the state file, encrypted (see app/privacy.py), so a public repository never
shows who subscribed. A state file that refers to an encrypted file which is
missing or can't be decrypted is never overwritten: the run stops instead.
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import shutil
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

from .util import iso, parse_iso, utcnow

log = logging.getLogger(__name__)

SCHEMA_VERSION = 2

EVENT_STATUSES = {
    "new",  # awaiting screening
    "selected",  # screening: select
    "maybe",  # screening: maybe
    "rejected",  # screening: reject
    "analysed",  # analysis complete and usable
    "analysis_rejected",  # model/grounding judged it unusable
    "failed",  # gave up after max attempts or no accessible evidence
    "included",  # shown in a delivered edition
}
EDITION_STATUSES = {"building", "ready", "delivering", "delivered", "failed"}


class StateError(Exception):
    """State is unreadable or structurally invalid."""


class StateVersionError(StateError):
    """State was written by a newer schema. Never overwrite it."""


class StateLockedError(StateVersionError):
    """The encrypted subscriber file is missing or can't be decrypted. Never
    overwrite the state (that would lose every subscriber): stop instead."""


def _write_atomic(path: Path, data: bytes, backup: Path | None = None) -> None:
    """Write ``data`` to ``path`` atomically (temp file + fsync + rename),
    copying the previous version to ``backup`` first."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".state-", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
            fh.flush()
            os.fsync(fh.fileno())
        if backup is not None and path.exists():
            shutil.copy2(path, backup)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def write_public_json(path: Path, data: dict) -> None:
    """Rewrite the state file as it is (e.g. the schedule gate's run counter),
    leaving any encrypted subscriber file and its stub untouched."""
    payload = json.dumps(data, ensure_ascii=False, indent=1, sort_keys=True)
    json.loads(payload)
    _write_atomic(Path(path), payload.encode("utf-8"), Path(path).with_name(Path(path).name + ".bak"))


def empty_state() -> dict:
    return {
        "schema_version": SCHEMA_VERSION,
        "created_at": iso(utcnow()),
        "updated_at": None,
        "articles": {},
        "events": {},
        "editions": {},
        "last_successful_edition": None,
        "source_health": {},
        "subscribers": {},
        "telegram": {"last_update_id": None},
        "runs": [],
        "notes": [],
    }


def migrate(data: dict) -> dict:
    """Upgrade older state formats in place, one version at a time."""
    version = data.get("schema_version", 0)
    if not isinstance(version, int):
        raise StateError("schema_version is not an integer")
    if version > SCHEMA_VERSION:
        raise StateVersionError(f"State schema {version} is newer than supported {SCHEMA_VERSION}; refusing to touch it")
    if version == 0:
        data = _migrate_v0_to_v1(data)
        version = 1
    if version == 1:
        data = _migrate_v1_to_v2(data)
    return data


def _migrate_v1_to_v2(data: dict) -> dict:
    """v2 adds subscribers (multiple recipients) and the Telegram update offset.

    v1 editions were delivered to a single fixed chat; their chunk records
    are kept as they were, under a "legacy" recipient key.
    """
    data.setdefault("subscribers", {})
    data.setdefault("telegram", {"last_update_id": None})
    for edition in (data.get("editions") or {}).values():
        if not isinstance(edition, dict) or "deliveries" in edition:
            continue
        sent = {str(c["index"]): c.get("message_id") for c in edition.get("chunks") or [] if isinstance(c, dict) and c.get("message_id")}
        if sent:
            done = edition.get("status") == "delivered"
            edition["deliveries"] = {"legacy": {"sent": sent, "status": "done" if done else "pending", "attempts": 1}}
    data["schema_version"] = 2
    data.setdefault("notes", []).append(f"Migrated from schema 1 at {iso(utcnow())}")
    return data


def _migrate_v0_to_v1(old: dict) -> dict:
    """v0 = prototype-era state: at most a list of processed URLs."""
    from .collector import article_id_for
    from .util import canonicalize_url, is_valid_http_url

    new = empty_state()
    now = iso(utcnow())
    for url in old.get("processed_urls") or []:
        if not is_valid_http_url(url):
            continue
        canonical = canonicalize_url(url)
        aid = article_id_for(canonical)
        new["articles"][aid] = {
            "id": aid,
            "source_id": "legacy",
            "source_name": "legacy",
            "title": "",
            "url": url,
            "canonical_url": canonical,
            "excerpt": "",
            "published_at": None,
            "retrieved_at": now,
            "date_status": "missing",
            "language": "",
            "event_id": None,
            "legacy": True,
        }
    new["notes"].append(f"Migrated from schema 0 at {now}")
    new["schema_version"] = 1
    return new


def validate(data: object) -> dict:
    """Check structure; drop individual malformed records instead of failing."""
    if not isinstance(data, dict):
        raise StateError("State root is not an object")
    for key, typ in (("articles", dict), ("events", dict), ("editions", dict), ("source_health", dict), ("subscribers", dict), ("telegram", dict), ("runs", list)):
        if not isinstance(data.get(key), typ):
            raise StateError(f"State field {key!r} missing or wrong type")
    dropped = 0
    for aid, art in list(data["articles"].items()):
        if not isinstance(art, dict) or art.get("id") != aid or not isinstance(art.get("canonical_url"), str):
            del data["articles"][aid]
            dropped += 1
    for eid, ev in list(data["events"].items()):
        if not isinstance(ev, dict) or ev.get("event_id") != eid or ev.get("status") not in EVENT_STATUSES or not isinstance(ev.get("article_ids"), list):
            del data["events"][eid]
            dropped += 1
    for date, ed in list(data["editions"].items()):
        if not isinstance(ed, dict) or ed.get("date") != date or ed.get("status") not in EDITION_STATUSES:
            del data["editions"][date]
            dropped += 1
    for cid, sub in list(data["subscribers"].items()):
        if not isinstance(sub, dict) or sub.get("chat_id") != cid or sub.get("status") not in ("active", "inactive"):
            del data["subscribers"][cid]
            dropped += 1
    last = data["telegram"].get("last_update_id")
    if last is not None and (isinstance(last, bool) or not isinstance(last, int)):
        data["telegram"]["last_update_id"] = None
    if dropped:
        log.warning("Dropped %d malformed state records", dropped)
        data.setdefault("notes", []).append(f"{iso(utcnow())}: dropped {dropped} malformed records on load")
    data.setdefault("notes", [])
    data.setdefault("last_successful_edition", None)
    return data


_LONG_AGO = datetime.min.replace(tzinfo=timezone.utc)


def _changed_at(record: object) -> datetime:
    """When a subscriber record last changed: joining and leaving both stamp it."""
    if not isinstance(record, dict):
        return _LONG_AGO
    return max(parse_iso(record.get("joined_at")) or _LONG_AGO, parse_iso(record.get("left_at")) or _LONG_AGO)


def _newer_records(encrypted: dict, plain: dict) -> dict:
    """Subscribers from both lists. For a chat id in both, the record that
    changed last wins (the plain one on a tie), so a stale plain list can't
    bring back someone who has left, nor drop someone who joined again."""
    out = dict(encrypted)
    for cid, record in plain.items():
        if cid not in out or _changed_at(record) >= _changed_at(out[cid]):
            out[cid] = record
    return out


def _done(record: object) -> bool:
    return isinstance(record, dict) and record.get("status") == "done"


def _merged_progress(encrypted: dict, plain: dict) -> dict:
    """Two unfinished delivery records for one chat: the plain one's status,
    and every message either side already sent (never sent again)."""
    out = {**encrypted, **plain}
    out["sent"] = {**(encrypted.get("sent") if isinstance(encrypted.get("sent"), dict) else {}),
                   **(plain.get("sent") if isinstance(plain.get("sent"), dict) else {})}
    for key in ("pdf_message_id", "monthly_pdf_message_id"):
        if not out.get(key) and encrypted.get(key):
            out[key] = encrypted[key]
    attempts = [r.get("attempts") for r in (encrypted, plain) if isinstance(r.get("attempts"), int)]
    if attempts:
        out["attempts"] = max(attempts)
    return out


def _merged_deliveries(encrypted: dict, plain: dict) -> dict:
    """One edition's delivery records from both sides. A finished delivery is
    never replaced by an unfinished one, and two unfinished ones keep all
    their progress, so nothing is sent twice; otherwise the plain one wins."""
    out = dict(encrypted)
    for cid, record in plain.items():
        old = out.get(cid)
        if _done(old) and not _done(record):
            continue
        if isinstance(old, dict) and isinstance(record, dict) and not _done(record):
            record = _merged_progress(old, record)
        out[cid] = record
    return out


class StateStore:
    def __init__(self, path: Path, retention_days: int = 14, max_run_history: int = 30, cipher=None):
        self.path = Path(path)
        self.retention_days = retention_days
        self.max_run_history = max_run_history
        self.recovered = False  # True when state had to be recovered/reset
        # app.privacy.Cipher: keep subscribers in the encrypted side file.
        self.cipher = cipher
        # (canonical private part, its ciphertext) as last read or written, so
        # an unchanged subscriber list doesn't produce a new file every run.
        self._private_cache: tuple[bytes, bytes] | None = None
        # The encrypted file was read with an older key: log the re-encryption.
        self._stale_key = False
        # After a load: True/False when the encrypted file is/isn't under the
        # current key (shown by `status`), None for a plain state.
        self.key_current: bool | None = None

    @property
    def backup_path(self) -> Path:
        return self.path.with_name(self.path.name + ".bak")

    @property
    def private_path(self) -> Path:
        return self.path.with_name(self.path.stem + ".private.enc")

    def _attach_private(self, raw: dict) -> dict:
        """Put the subscribers and delivery records back from the encrypted file."""
        from .privacy import PrivacyError, canonical, merge

        info = raw.get("private")
        raw.pop("private", None)
        if not self.private_path.exists():
            if isinstance(info, dict):
                raise StateLockedError(
                    f"{self.path.name} says the subscriber list is in {self.private_path.name}, but that file is missing. "
                    "Restore it from the repository history; nothing was overwritten."
                )
            return raw  # plain state (before encryption) or a fresh one
        # The encrypted file holds the subscriber list. A run that can't read it
        # must not go on with whatever plain list state.json shows (an empty one,
        # kept for older code, or one written by older code): it would send to
        # nobody and save that.
        if self.cipher is None:
            raise StateLockedError(
                f"The subscriber list is encrypted in {self.private_path.name}, but encryption isn't configured for this "
                "run (BCS_ENCRYPT_PRIVATE and TELE_BOT_TOKEN / STATE_KEY). Nothing was overwritten."
            )
        token = self.private_path.read_bytes()
        if isinstance(info, dict) and info.get("sha256") and info["sha256"] != hashlib.sha256(token).hexdigest():
            log.warning("%s does not match the stub in %s; using the encrypted file", self.private_path.name, self.path.name)
            raw.setdefault("notes", []).append(f"{iso(utcnow())}: encrypted subscriber file did not match its stub")
        try:
            blob = self.cipher.decrypt(token)
            private = json.loads(blob.decode("utf-8"))
            merged = merge(raw, private)
        except (PrivacyError, UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise StateLockedError(f"{exc}" if isinstance(exc, PrivacyError) else f"{self.private_path.name} is unreadable after decryption ({type(exc).__name__}); nothing was overwritten") from exc
        # Plain entries next to the encrypted file come from older code (e.g.
        # after a revert, people who pressed Start or Stop meanwhile), a hand
        # edit, or an old state.json restored from history. Keep both: per chat
        # id the record changed last wins (plain on a tie), nothing is dropped,
        # and the next save moves them into the encrypted file.
        changed = False
        plain = raw.get("subscribers") if isinstance(raw.get("subscribers"), dict) else {}
        if plain:
            merged["subscribers"] = _newer_records(merged["subscribers"], plain)
            changed = True
        private_deliveries = private.get("deliveries") if isinstance(private.get("deliveries"), dict) else {}
        for key, ed in (raw.get("editions") or {}).items():
            plain_d = ed.get("deliveries") if isinstance(ed, dict) else None
            if isinstance(plain_d, dict) and plain_d and isinstance(private_deliveries.get(key), dict):
                merged["editions"][key]["deliveries"] = _merged_deliveries(private_deliveries[key], plain_d)
                changed = True
        if changed:
            log.warning("Plain subscriber records found next to %s; merged them into the encrypted list", self.private_path.name)
            merged.setdefault("notes", []).append(f"{iso(utcnow())}: merged plain subscriber records into the encrypted list")
        self._stale_key = not self.cipher.is_current(token)
        self.key_current = not self._stale_key
        if self._stale_key:
            # Encrypted with an older key (STATE_KEY added or rotated): the next
            # save re-encrypts it with the current one even if nothing changed.
            # Only a later run can confirm that save was committed.
            log.warning(
                "%s is still encrypted with an older key; a run that saves the state re-encrypts it. Keep the old value "
                "in STATE_KEY until a status run, started after a run that saved the state, reports the file as "
                "encrypted with the current key.",
                self.private_path.name,
            )
            changed = True
        self._private_cache = None if changed else (canonical(private), token)
        return merged

    def _read(self, path: Path) -> dict:
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise StateError(f"Cannot read {path.name}: {type(exc).__name__}") from exc
        if not isinstance(raw, dict):
            raise StateError("State root is not an object")
        if isinstance(raw.get("schema_version"), int) and raw["schema_version"] > SCHEMA_VERSION:
            return migrate(raw)  # raises StateVersionError before anything else is touched
        return validate(migrate(self._attach_private(raw)))

    def load(self) -> dict:
        if not self.path.exists():
            if self.backup_path.exists():
                log.warning("State file missing; trying backup")
                try:
                    data = self._read(self.backup_path)
                    self.recovered = True
                    return data
                except StateVersionError:
                    raise
                except StateError:
                    pass
            if self.private_path.exists():
                raise StateLockedError(f"{self.path.name} is missing but {self.private_path.name} exists; restore the state file instead of starting over")
            log.info("No state file; starting fresh")
            return empty_state()
        try:
            return self._read(self.path)
        except StateVersionError:
            raise
        except StateError as exc:
            log.error("State is corrupt (%s); preserving a copy and attempting recovery", exc)
            stamp = utcnow().strftime("%Y%m%dT%H%M%SZ")
            shutil.copy2(self.path, self.path.with_name(f"{self.path.name}.corrupt-{stamp}"))
            self.recovered = True
            if self.backup_path.exists():
                try:
                    data = self._read(self.backup_path)
                    data["notes"].append(f"{iso(utcnow())}: recovered from backup after corruption")
                    return data
                except StateVersionError:
                    raise
                except StateError:
                    pass
            if self.private_path.exists():
                raise StateLockedError(f"{self.path.name} is corrupt and no backup was usable; refusing to start over while {self.private_path.name} holds the subscriber list")
            data = empty_state()
            data["notes"].append(f"{iso(utcnow())}: state was corrupt and no backup was usable; started fresh")
            return data

    def save(self, state: dict) -> None:
        state["schema_version"] = SCHEMA_VERSION
        state["updated_at"] = iso(utcnow())
        if self.cipher is not None:
            from .privacy import canonical, split, stub

            public, private = split(state)
            blob = canonical(private)
            if self._private_cache and self._private_cache[0] == blob and self.private_path.exists():
                token = self._private_cache[1]  # unchanged: keep the file as it is
            else:
                token = self.cipher.encrypt(blob)
                _write_atomic(self.private_path, token)
                self._private_cache = (blob, token)
                if self._stale_key:
                    self._stale_key = False
                    log.info("%s re-encrypted with the current key (in effect once this run's state is committed)", self.private_path.name)
            public["private"] = stub(private, token, self.private_path.name)
            # An empty list, not none: code from before the encryption (e.g.
            # after a revert) then reads this file as a state with no
            # subscribers instead of a corrupt one it would replace with an
            # empty state; the encrypted list stays and is read again later.
            public["subscribers"] = {}
        else:
            public = dict(state)
            public.pop("private", None)
        payload = json.dumps(public, ensure_ascii=False, indent=1, sort_keys=True)
        json.loads(payload)  # never write something we cannot read back
        _write_atomic(self.path, payload.encode("utf-8"), self.backup_path)

    def prune(self, state: dict, now: datetime | None = None) -> int:
        """Remove old articles/events/editions/runs to keep the file small.

        Delivered edition records and events still referenced by an edition
        within the retention window are kept.
        """
        now = now or utcnow()
        cutoff = now - timedelta(days=self.retention_days)
        removed = 0
        for aid, art in list(state["articles"].items()):
            seen = parse_iso(art.get("retrieved_at"))
            if seen and seen < cutoff:
                del state["articles"][aid]
                removed += 1
        for eid, ev in list(state["events"].items()):
            alive = [a for a in ev["article_ids"] if a in state["articles"]]
            if not alive:
                del state["events"][eid]
                removed += 1
            else:
                ev["article_ids"] = alive
        edition_cutoff = (now - timedelta(days=max(self.retention_days, 30))).date().isoformat()
        for date in list(state["editions"]):
            if date < edition_cutoff:
                del state["editions"][date]
                removed += 1
        state["runs"] = state["runs"][-self.max_run_history :]
        state["notes"] = state.get("notes", [])[-20:]
        return removed
