"""The feed for the app under test: the editions it was built with, and a new
one from the moment the tour publishes it. The emulator finds this machine at
10.0.2.2."""

from __future__ import annotations

import hashlib
import json
import threading
from datetime import date, datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from words import bn

PORT = 8787
MONTHS = ["জানুয়ারি", "ফেব্রুয়ারি", "মার্চ", "এপ্রিল", "মে", "জুন", "জুলাই", "আগস্ট", "সেপ্টেম্বর", "অক্টোবর", "নভেম্বর", "ডিসেম্বর"]
NEW_HEADLINE = "নতুন সংখ্যার প্রথম খবর, শুধু পরীক্ষার জন্য"


class Feed:
    def __init__(self, seed: Path):
        texts = json.loads(seed.read_text(encoding="utf-8"))["editions"]
        self.files = {json.loads(t)["key"]: t.encode("utf-8") for t in texts}
        self.asked: list[tuple[str, int]] = []
        self.down = False
        self._changed = datetime.now(timezone.utc)
        feed = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):  # noqa: N802
                status, body, tag = feed.answer(self.path, self.headers.get("If-None-Match"))
                feed.asked.append((self.path, status))
                self.send_response(status)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                if tag:
                    self.send_header("ETag", tag)
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        self._server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
        self._server.daemon_threads = True
        threading.Thread(target=self._server.serve_forever, daemon=True).start()

    @property
    def newest(self) -> str:
        return max(self.files)

    def edition(self, key: str) -> dict:
        return json.loads(self.files[key])

    def publish(self, day: date, headline: str = NEW_HEADLINE) -> dict:
        """An edition of [day], made from the newest one, with a first
        [headline] of its own."""
        d = self.edition(self.newest)
        key = day.isoformat()
        d.update(key=key, date=key, date_bn=f"{bn(day.day)} {MONTHS[day.month - 1]} {bn(day.year)}", kind="daily", delivered_at=f"{key}T02:00:20+00:00")
        new = {}
        for s in d["stories"]:
            new[s["id"]] = f"{s['id']}t{day:%m%d}"
            s["id"] = new[s["id"]]
        d["stories"][0]["headline"] = headline
        for q in d["mcqs"]:
            q["story_id"] = new.get(q.get("story_id"))
        self.files[key] = (json.dumps(d, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")
        self._changed = datetime.now(timezone.utc)
        return d

    def _index(self) -> bytes:
        editions = []
        for key in sorted(self.files, reverse=True):
            raw = self.files[key]
            d = json.loads(raw)
            editions.append({
                "key": key, "date": d["date"], "date_bn": d["date_bn"], "kind": d["kind"], "stories": len(d["stories"]), "mcqs": len(d["mcqs"]),
                "weekly": bool(d.get("weekly")), "headlines": [s["headline"] for s in d["stories"][:3]],
                "hash": hashlib.sha256(raw).hexdigest()[:16], "bytes": len(raw),
            })
        doc = {"schema": 1, "updated_at": f"{self._changed:%Y-%m-%dT%H:%M:%SZ}", "latest": self.newest, "editions": editions}
        return (json.dumps(doc, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")

    def answer(self, path: str, tag: str | None) -> tuple[int, bytes, str | None]:
        if self.down:
            return 503, b"{}", None
        name = path.split("?")[0].removeprefix("/v1/")
        if name == "index.json":
            body = self._index()
        elif name == "latest.json":
            body = self.files[self.newest]
        elif name.startswith("editions/") and name.removeprefix("editions/").removesuffix(".json") in self.files:
            body = self.files[name.removeprefix("editions/").removesuffix(".json")]
        else:
            return 404, b"404\n", None
        mark = f'"{hashlib.sha256(body).hexdigest()[:20]}"'
        return (304, b"", mark) if tag == mark else (200, body, mark)
