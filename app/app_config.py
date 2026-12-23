"""config/app.json: what the owner tells every installed app without an update.

    {"schema": 1,
     "bases": ["https://bcs.shahriarahmed.net/v1/"],
     "share_url": "https://play.google.com/store/apps/details?id=net.shahriarahmed.bcsdailynews",
     "android": {"latest_code": 3, "latest_name": "1.1.0", "min_code": 1, "url": "https://t.me/BCSDailyNews/57"},
     "notice": {"id": "2027-01-01", "title": "...", "body": "...", "url": null, "until": "2027-01-05"}}

Every part is optional. A part that is not valid is left out on its own and
named in the warnings; it never stops the feed. The result goes into
feed/v1/index.json as ``app``.

The file isn't signed, so whoever could change it must not be able to send
readers to a feed, a page or an app of their own: only the owner's addresses
count. The app checks the same rules again (mobile/lib/core/links.dart and
mobile/lib/data/feed.dart); tests/app_settings_cases.json holds both to them.
"""

from __future__ import annotations

import json
import re
from datetime import date
from pathlib import Path
from urllib.parse import SplitResult, urlsplit

SCHEMA = 1
MAX_BASES = 3
APP_ID = "net.shahriarahmed.bcsdailynews"
OWN_DOMAIN = "shahriarahmed.net"
OWN_TELEGRAM = ("BCSDailyNews", "BCSNWZ_bot", "igfrostt")
PLAY_PAGE = f"https://play.google.com/store/apps/details?id={APP_ID}"
_TO_V1 = r"/(?:[A-Za-z0-9._~-]+/)*v1/"
# Only the branch main: GitHub and jsDelivr also give out what strangers have
# put into a pull request, under the owner's name.
_FOLDERS = {
    "raw.githubusercontent.com": re.compile(r"/fr-ost/[A-Za-z0-9._-]+/main" + _TO_V1),
    "cdn.jsdelivr.net": re.compile(r"/gh/fr-ost/[A-Za-z0-9._-]+@main" + _TO_V1),
}
_RELEASES = re.compile(r"/fr-ost/[A-Za-z0-9._-]+/releases(?:/.*)?")
_POST = re.compile(r"/BCSDailyNews/\d{1,9}")
_NAME = re.compile(r"\d{1,4}(?:\.\d{1,4}){1,3}")
_NOTICE_ID = re.compile(r"[A-Za-z0-9._-]{1,40}")


def _https(value: object) -> SplitResult | None:
    """The parts of a plain https address: no port, user, control character
    or space, and no way back up."""
    if not isinstance(value, str) or not value.isascii() or len(value) > 300 or re.search(r"[\s\x00-\x20\x7f\\<>\"]|(?:\.|%2e){2}", value, re.I):
        return None
    try:
        parts = urlsplit(value)
        port = parts.port
    except ValueError:
        return None
    return parts if parts.scheme == "https" and port is None and "@" not in parts.netloc else None


def _own_host(host: str | None) -> bool:
    return host == OWN_DOMAIN or (host or "").endswith("." + OWN_DOMAIN)


def _bare(value: object) -> SplitResult | None:
    """The same with nothing after the path."""
    parts = _https(value)
    return parts if parts and "?" not in value and "#" not in value else None


def feed_base(value: object) -> str | None:
    """A mirror's address: the folder of the owner's that holds index.json,
    so it ends in /v1/."""
    parts = _bare(value)
    if not parts:
        return None
    folder = _FOLDERS.get(parts.hostname or "", re.compile(_TO_V1) if _own_host(parts.hostname) else None)
    return value if folder and folder.fullmatch(parts.path) else None


def update_page(value: object) -> str | None:
    """Where a newer version of the app may be offered: its page on Google
    Play, a post in the owner's Telegram channel, the owner's releases on
    GitHub. Nothing may follow the address: of two ids Google Play takes the
    first, and ``?comment=`` opens a stranger's words under a post."""
    if value == PLAY_PAGE:
        return PLAY_PAGE
    parts = _bare(value)
    pages = {"t.me": _POST, "github.com": _RELEASES}.get(parts.hostname or "") if parts else None
    return value if pages and pages.fullmatch(parts.path) else None


def own_page(value: object) -> str | None:
    """A page of the owner's: an update page, their site, their Telegram."""
    parts = _https(value)
    if not parts:
        return None
    telegram = _bare(value) and parts.hostname == "t.me" and parts.path.split("/")[1:2] and parts.path.split("/")[1] in OWN_TELEGRAM
    return value if update_page(value) or _own_host(parts.hostname) or telegram else None


def _text(value: object, limit: int) -> str | None:
    text = re.sub(r"\s+", " ", value).strip() if isinstance(value, str) else ""
    return text if 0 < len(text) <= limit else None


def _code(value: object) -> int | None:
    return value if isinstance(value, int) and not isinstance(value, bool) and 1 <= value <= 2_100_000_000 else None


def checked(raw: object, today: date) -> tuple[dict, list[str]]:
    """The valid parts of the file, and a warning for each part left out."""
    out: dict = {"schema": SCHEMA}
    warnings: list[str] = []
    if not isinstance(raw, dict) or raw.get("schema") != SCHEMA:
        return out, ['the file must be an object with "schema": 1']
    warnings += [f"unknown key {k!r}" for k in raw if k not in ("schema", "bases", "share_url", "android", "notice")]
    if raw.get("bases") is not None:
        given = raw["bases"] if isinstance(raw["bases"], list) else [raw["bases"]]
        good = list(dict.fromkeys(b for b in (feed_base(v) for v in given) if b))
        warnings += [f"bases: not an https folder of the owner's ending in /v1/: {v!r}" for v in given if not feed_base(v)]
        warnings += [f"bases: only the first {MAX_BASES} are used"] if len(good) > MAX_BASES else []
        if good:
            out["bases"] = good[:MAX_BASES]
    if raw.get("share_url") is not None:
        if own_page(raw["share_url"]):
            out["share_url"] = raw["share_url"]
        else:
            warnings.append("share_url: not a page of the owner's")
    if raw.get("android") is not None:
        a = raw["android"] if isinstance(raw["android"], dict) else {}
        latest, name, least = _code(a.get("latest_code")), _text(a.get("latest_name"), 20), _code(a.get("min_code", 1))
        url = update_page(a.get("url"))
        if latest and least and least <= latest and name and _NAME.fullmatch(name) and url:
            out["android"] = {"latest_code": latest, "latest_name": name, "min_code": least, "url": url}
        else:
            warnings.append("android: needs latest_code >= min_code >= 1, latest_name like 1.2.0 and the url of the app's page on Google Play, of a post in the Telegram channel or of the releases on GitHub, with nothing after it")
    if raw.get("notice") is not None:
        n = raw["notice"] if isinstance(raw["notice"], dict) else {}
        try:
            until = date.fromisoformat(n.get("until", ""))
        except (TypeError, ValueError):
            until = None
        nid, title, body = n.get("id"), _text(n.get("title"), 60), _text(n.get("body"), 300)
        url = own_page(n.get("url")) if n.get("url") is not None else None
        if not (isinstance(nid, str) and _NOTICE_ID.fullmatch(nid) and title and body and until) or (n.get("url") is not None and not url):
            warnings.append("notice: needs id (letters, digits, . _ -), title (up to 60), body (up to 300), until (YYYY-MM-DD) and a page of the owner's as url, or none")
        elif until >= today:
            out["notice"] = {"id": nid, "title": title, "body": body, "url": url, "until": until.isoformat()}
    return out, warnings


def load(path: Path, today: date, previous: object = None) -> tuple[dict | None, list[str]]:
    """What goes into the feed as ``app``: None without the file. A file that
    can't be read as JSON keeps ``previous`` (the feed's current value), so a
    typo never withdraws the mirrors from the installed apps."""
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return None, []
    except (OSError, ValueError) as exc:
        return (previous if isinstance(previous, dict) else None), [f"not readable ({type(exc).__name__}); the last valid settings stay"]
    return checked(raw, today)
