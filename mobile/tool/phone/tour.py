"""Uses the app on a real Android system the way a reader would, from the first
start to the next morning's notification, and looks for crashes on the way.

    python3 tour.py APK_FOLDER OUT_FOLDER

APK_FOLDER has emulator-1.apk and emulator-2.apk (the same app, the second
with a higher number), both reading the feed this script serves. OUT_FOLDER
gets a picture of every step. Ends with an error if a step failed.
"""

from __future__ import annotations

import sys
import time
import traceback
from datetime import date, datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from feed import Feed  # noqa: E402
from phone import DHAKA, Phone, PhoneError  # noqa: E402
from words import words  # noqa: E402

PACKAGE = "net.shahriarahmed.bcsdailynews.trial"
ACTIVITY = "net.shahriarahmed.bcsdailynews.MainActivity"
S = words()


class Tour:
    def __init__(self, apks: Path, out: Path):
        self.apks, self.phone = apks, Phone(PACKAGE, out)
        self.feed = Feed(Path(__file__).resolve().parents[2] / "assets" / "seed" / "editions.json")
        self.day = date.fromisoformat(self.feed.newest) + timedelta(days=1)
        self.failed: list[str] = []

    def at(self, hour: int, minute: int = 0, second: int = 0) -> datetime:
        return datetime(self.day.year, self.day.month, self.day.day, hour, minute, second, tzinfo=DHAKA)

    def step(self, name: str, what, needs: bool = False) -> None:
        """Runs one step; a failed one is noted, photographed, and the tour
        goes on, unless everything after it [needs] it."""
        began = time.monotonic()
        try:
            what()
            for bad in self.phone.trouble():
                raise PhoneError(f"in the phone's log:\n{bad}")
        except Exception as exc:
            self.failed.append(name)
            print(f"FAIL  {name} ({time.monotonic() - began:.0f} s)\n      {exc if isinstance(exc, PhoneError) else traceback.format_exc()}", flush=True)
            try:
                self.phone.shot(f"FAILED-{name}")
                self.phone.clear_log()
            except Exception:
                pass
            if needs:
                raise SystemExit(1) from None
        else:
            print(f"ok    {name} ({time.monotonic() - began:.0f} s)", flush=True)

    # ---- the steps
    def install(self) -> None:
        p = self.phone
        p.root()
        p.set_zone()
        p.set_clock(self.at(7, 30))
        p.clear_log()
        p.adb("install", str(self.apks / "emulator-1.apk"), timeout=180)

    def first_start(self) -> None:
        p = self.phone
        took = p.start(ACTIVITY)
        print(f"      first picture after {took} ms")
        time.sleep(3)
        p.shot("first-start")
        print("      on the screen: " + " | ".join(p.text().split("\n"))[:600])

    def run(self) -> int:
        self.step("install", self.install, needs=True)
        self.step("first start", self.first_start, needs=True)
        print(f"{len(self.failed)} step(s) failed" + (": " + ", ".join(self.failed) if self.failed else ""))
        return 1 if self.failed else 0


if __name__ == "__main__":
    sys.exit(Tour(Path(sys.argv[1]), Path(sys.argv[2])).run())
