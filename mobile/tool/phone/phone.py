"""A phone at the other end of adb: reads what is on its screen and uses it the
way a reader would. Standard library only.

What Flutter draws is known to Android through the texts for TalkBack, so
finding a button here also proves that a blind reader can find it.
"""

from __future__ import annotations

import re
import struct
import subprocess
import time
import unicodedata
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

DHAKA = timezone(timedelta(hours=6))


class PhoneError(Exception):
    """Something on the phone isn't as it should be."""


def norm(text: str) -> str:
    """য় and ড় have two spellings, texts of several parts have line breaks, and
    the app marks where a line may not end (a no-break space) or may."""
    return " ".join(re.sub("[\u200b-\u200d]", "", unicodedata.normalize("NFC", text or "")).split())


@dataclass(frozen=True)
class Node:
    label: str
    kind: str  # the last part of the class: Button, EditText, View …
    box: tuple[int, int, int, int]
    clickable: bool
    enabled: bool
    checked: bool
    selected: bool
    package: str

    @property
    def middle(self) -> tuple[int, int]:
        a, b, c, d = self.box
        return (a + c) // 2, (b + d) // 2

    @property
    def area(self) -> int:
        a, b, c, d = self.box
        return max(0, c - a) * max(0, d - b)


@dataclass
class Picture:
    """What the screen shows, to look at single points of it."""

    width: int
    height: int
    pixels: bytes

    def at(self, x: float, y: float) -> tuple[int, int, int]:
        """The colour at [x] and [y], from 0 at the left and top to 1."""
        i = 4 * (round(y * (self.height - 1)) * self.width + round(x * (self.width - 1)))
        return self.pixels[i], self.pixels[i + 1], self.pixels[i + 2]


class Phone:
    def __init__(self, package: str, out: Path):
        self.package = package
        self.out = out
        self.out.mkdir(parents=True, exist_ok=True)
        self._shots = 0
        self.api = int(self.sh("getprop ro.build.version.sdk"))
        # In a container (start-arm.sh) the clock is that of the machine.
        self.container = self.sh("getprop ro.hardware") == "redroid"
        size = re.search(r"(\d+)x(\d+)", self.sh("wm size"))
        self.width, self.height = (int(size[1]), int(size[2])) if size else (720, 1600)
        self._life = ""

    # ---- adb
    def adb(self, *args: str, timeout: float = 60, check: bool = True, binary: bool = False):
        done = self._adb(args, timeout)
        # The line can close before the end of an answer has come: adb ends with
        # 255 then and gives no reason (Android 7, 23 December 2026: twice after
        # "date +%s", once with the time, once without). A tap was made by then
        # and isn't made again; nothing else does harm a second time.
        if args[0] == "shell" and done.returncode == 255 and not done.stderr:
            if args[1].startswith("input "):
                check = False
            else:
                done = self._adb(args, timeout)
        if check and done.returncode:
            raise PhoneError(f"adb {' '.join(args)[:80]} ({done.returncode}): {(done.stderr or done.stdout).decode(errors='replace').strip()[:300]}")
        return done.stdout if binary else done.stdout.decode("utf-8", "replace").replace("\r\n", "\n").strip()

    @staticmethod
    def _adb(args: tuple[str, ...], timeout: float) -> subprocess.CompletedProcess[bytes]:
        try:
            return subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            raise PhoneError(f"adb {' '.join(args)[:80]}: no answer in {timeout:.0f} s") from None

    def sh(self, command: str, **kw) -> str:
        return self.adb("shell", command, **kw)

    def install(self, *what: str) -> None:
        """Once in a while the emulator doesn't answer to this (Android 7, 22
        December 2026: nothing at all in its log for three minutes)."""
        try:
            self.adb("install", *what, timeout=120)
        except PhoneError as e:
            if "no answer" not in str(e):
                raise
            self.adb("reconnect", check=False)
            self.adb("wait-for-device", timeout=60)
            self.adb("install", *what, timeout=180)

    def root(self) -> None:
        """The emulator's system lets a test set its clock and read the app's
        files. adb connects anew for that, and after a restart of the phone it
        was once not there again in time (Android 7, 22 December 2026)."""
        end = time.monotonic() + 60
        while True:
            self.adb("root", check=False)
            time.sleep(2)
            self.adb("wait-for-device", timeout=60)
            if self.sh("id -u", check=False) == "0":
                self._life = self._this_life()
                return
            if time.monotonic() > end:
                raise PhoneError("no root on this phone")

    # ---- the screen
    _HANGS = re.compile(r"(isn.t responding|keeps stopping|has stopped)$")

    def nodes(self) -> list[Node]:
        """What the screen says, from top to bottom. On a busy emulator Android
        may complain about one of its own programs, and that lies over the app:
        "Pixel Launcher isn't responding" (Android 17, 22 December 2026). It is
        told to wait. What goes wrong in the app itself is in the log too."""
        for attempt in range(6):
            raw = self.sh("uiautomator dump /data/local/tmp/ui.xml > /dev/null 2>&1; cat /data/local/tmp/ui.xml; rm -f /data/local/tmp/ui.xml", check=False)
            try:
                tree = ET.fromstring(raw[raw.index("<?xml"):raw.rindex(">") + 1])
            except (ValueError, ET.ParseError):
                time.sleep(1 + attempt)  # "could not get idle state": something moves
                continue
            out = []
            for n in tree.iter("node"):
                box = tuple(int(x) for x in re.findall(r"-?\d+", n.get("bounds", "")))
                if len(box) != 4:
                    continue
                label = "\n".join(t for t in (n.get("text"), n.get("content-desc"), n.get("hint")) if t)
                out.append(Node(label, (n.get("class") or "").rsplit(".", 1)[-1], box, n.get("clickable") == "true", n.get("enabled") == "true",
                                n.get("checked") == "true", n.get("selected") == "true", n.get("package") or ""))
            complaint = next((n.label for n in out if n.package == "android" and self._HANGS.search(n.label)), None)
            button = next((n for word in ("Wait", "Close app", "OK") for n in out if n.label == word), None)
            if not complaint or not button or attempt == 5:
                return out
            print(f"      in the way: {complaint}", flush=True)
            self.tap(button)
        raise PhoneError("the screen could not be read")

    def text(self) -> str:
        return "\n".join(n.label for n in self.nodes() if n.label)

    def find(self, words: str, nodes: list[Node] | None = None, clickable: bool | None = None) -> Node | None:
        """The node that says exactly this, else the smallest one that has it."""
        want = norm(words)
        found = [n for n in (nodes if nodes is not None else self.nodes())
                 if want in norm(n.label) and n.area and (clickable is None or n.clickable == clickable)]
        exact = [n for n in found if norm(n.label) == want]
        return min(exact or found, key=lambda n: n.area, default=None)

    def wait(self, words: str, seconds: float = 20, clickable: bool | None = None) -> Node:
        end = time.monotonic() + seconds
        while True:
            nodes = self.nodes()
            node = self.find(words, nodes, clickable)
            if node:
                return node
            if time.monotonic() > end:
                raise PhoneError(f"“{words}” is not on the screen; there is: " + " | ".join(norm(n.label)[:40] for n in nodes if n.label)[:600])
            time.sleep(0.5)

    def wait_exactly(self, words: str, seconds: float = 20) -> Node:
        """For the phone's own buttons: "Allow", not "Don't allow"."""
        end = time.monotonic() + seconds
        while True:
            nodes = self.nodes()
            node = next((n for n in nodes if norm(n.label).lower() == words.lower() and n.area), None)
            if node:
                return node
            if time.monotonic() > end:
                raise PhoneError(f"no button “{words}”; there is: " + " | ".join(norm(n.label)[:40] for n in nodes if n.label)[:600])
            time.sleep(0.5)

    def wait_for_app(self, seconds: float = 60) -> None:
        """Until the app has drawn something that can be read."""
        end = time.monotonic() + seconds
        while not any(n.label and n.package == self.package for n in self.nodes()):
            if time.monotonic() > end:
                raise PhoneError(f"the app shows nothing; in front: {self.top()}")
            time.sleep(0.5)

    def field(self, hint: str) -> Node:
        """A field to write in."""
        for n in self.nodes():
            if n.kind == "EditText":
                return n
        return self.wait(hint)

    def gone(self, words: str, seconds: float = 10) -> None:
        end = time.monotonic() + seconds
        while self.find(words):
            if time.monotonic() > end:
                raise PhoneError(f"“{words}” is still on the screen")
            time.sleep(0.5)

    def shows(self, words: str) -> bool:
        return self.find(words) is not None

    def tap(self, what: str | Node, seconds: float = 20) -> Node:
        node = what if isinstance(what, Node) else self.wait(what, seconds)
        x, y = node.middle
        self.sh(f"input tap {x} {y}")
        time.sleep(0.6)
        return node

    def scroll(self, down: bool = True, share: float = 0.5) -> None:
        a, b = int(self.height * (0.5 + share / 2)), int(self.height * (0.5 - share / 2))
        self.sh(f"input swipe {self.width // 2} {a if down else b} {self.width // 2} {b if down else a} 350")
        time.sleep(0.7)

    def swipe_sideways(self, onward: bool = True) -> None:
        a, b = int(self.width * 0.85), int(self.width * 0.15)
        y = int(self.height * 0.55)
        self.sh(f"input swipe {a if onward else b} {y} {b if onward else a} {y} 250")
        time.sleep(0.8)

    def scroll_to(self, words: str, most: int = 14, down: bool = True, clickable: bool | None = None) -> Node:
        """Scrolls until it is on the screen, clear of the bars at its edges."""
        before = None
        for _ in range(most):
            nodes = self.nodes()
            node = self.find(words, nodes, clickable)
            if node and self.height * 0.08 < node.middle[1] < self.height * 0.86:
                return node
            now = [(n.label, n.box) for n in nodes]
            if now == before:
                if node:
                    return node
                break
            before = now
            self.scroll(down, 0.45)
        raise PhoneError(f"“{words}” was not found on the page; its end says: " + " | ".join(norm(n.label)[:40] for n in self.nodes() if n.label)[-500:])

    def back(self) -> None:
        self.sh("input keyevent KEYCODE_BACK")
        time.sleep(0.8)

    def keyboard_away(self) -> None:
        if "mInputShown=true" in self.sh("dumpsys input_method"):
            self.back()

    def home(self) -> None:
        self.sh("input keyevent KEYCODE_HOME")
        time.sleep(0.8)

    def type(self, latin: str) -> None:
        self.sh(f"input text '{latin}'")
        time.sleep(0.8)

    def shot(self, name: str) -> Path:
        self._shots += 1
        path = self.out / f"{self._shots:02d}-{name}.png"
        path.write_bytes(self.adb("exec-out", "screencap", "-p", binary=True))
        return path

    def picture(self) -> Picture:
        """Android 7 once sent only a part of it (22 December 2026)."""
        for _ in range(4):
            raw = self.adb("exec-out", "screencap", binary=True)
            if len(raw) > 12:
                width, height = struct.unpack_from("<II", raw)
                if len(raw) >= 12 + 4 * width * height:
                    return Picture(width, height, raw[len(raw) - 4 * width * height :])
            time.sleep(1)
        raise PhoneError(f"the picture of the screen came incomplete each time ({len(raw)} bytes)")

    def file(self, path: str) -> bytes:
        """One of the phone's files, and all of it."""
        size, came = int(self.sh(f"stat -c %s '{path}'")), b""
        for _ in range(4):
            came = self.adb("exec-out", "cat", path, binary=True)
            if len(came) == size:
                return came
            time.sleep(1)
        raise PhoneError(f"{path} came with {len(came)} of its {size} bytes each time")

    # ---- the app
    def start(self, activity: str) -> int:
        """Opens the app from its icon; returns the milliseconds to its first picture."""
        out = self.sh(f"am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n {self.package}/{activity}", timeout=90)
        took = re.search(r"TotalTime: (\d+)", out)
        return int(took[1]) if took else -1

    def kill(self) -> None:
        """Ends the app in the background, as Android does when it needs the
        memory: its alarms stay, and so does the state its pages have saved.
        Android 7's own command for it, "am kill", does nothing for a while."""
        self.home()
        time.sleep(2)
        before = self.pid()
        if before:
            self.sh(f"kill -9 {before}", check=False)
            time.sleep(1)
            if self.pid() == before:
                raise PhoneError("the app was not ended")

    def stop(self) -> None:
        """'Force stop' in the phone's settings: its alarms go too."""
        self.sh(f"am force-stop {self.package}")
        time.sleep(1)

    def pid(self) -> str:
        return self.sh(f"pidof {self.package}", check=False)

    def reboot(self) -> None:
        # What the reader has allowed is written down when a phone is switched
        # off, or half an hour later; this restart takes neither way.
        self.sh("cmd appops write-settings", check=False)
        self.adb("reboot")
        time.sleep(5)
        self._started()
        # The lock screen, if there is one.
        self.sh("input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard", check=False)
        time.sleep(3)

    def _started(self) -> None:
        """Waits until the phone is on again after a restart."""
        self.adb("wait-for-device", timeout=240)
        end = time.monotonic() + 240
        while self.sh("getprop sys.boot_completed", check=False) != "1":
            if time.monotonic() > end:
                raise PhoneError("the phone did not start again")
            time.sleep(2)
        self.root()

    def _this_life(self) -> str:
        """Another word after each start of the phone's kernel."""
        return self.sh("cat /proc/sys/kernel/random/boot_id", check=False)

    def crashed(self) -> str:
        """How the phone's own system has ended by itself, or nothing if it is
        still the same. An emulated phone's kernel once did with a newspaper's
        page open in the browser ("kernel_panic", Android 14, 23 December 2026):
        nothing on that phone was as the tour had set it any more. What the
        kernel said last is kept."""
        before = self._life
        if self.container or not before:
            return ""
        try:
            self.adb("wait-for-device", timeout=120)
            if self._this_life() == before:
                return ""
            self._started()
        except PhoneError as e:
            return str(e)
        # It was only out of reach for a moment.
        if self._life == before:
            return ""
        (self.out / "CRASHED-kernel.txt").write_text(self.sh("cat /sys/fs/pstore/console-ramoops*", check=False), encoding="utf-8")
        return self.sh("getprop sys.boot.reason", check=False) or "it doesn't say why"

    def browser_in_use(self) -> None:
        """Chrome's pages for its own first start would open in place of a link,
        and not above the app but apart from it."""
        flags = "/data/local/tmp/chrome-command-line"
        self.sh(f"echo 'chrome --disable-fre' > {flags}; chmod 644 {flags}; am force-stop com.android.chrome", check=False)

    def network(self, on: bool, seconds: float = 60) -> None:
        """Wi-Fi and mobile data. Switched on, the phone also leaves flight
        mode, which a random tap may have chosen."""
        if not on:
            self.sh("svc wifi disable; svc data disable")
            return
        if self.api >= 30:
            self.sh("cmd connectivity airplane-mode disable")
        else:
            self.sh("settings put global airplane_mode_on 0; am broadcast -a android.intent.action.AIRPLANE_MODE --ez state false > /dev/null")
        self.sh("svc wifi enable; svc data enable")
        end = time.monotonic() + seconds
        while "10.0.2.2" not in self.sh("ping -c 1 -W 2 10.0.2.2 | tail -3", check=False):
            if time.monotonic() > end:
                raise PhoneError("the phone has no network")
            time.sleep(1)

    def top(self) -> str:
        """The activity in front."""
        out = self.sh("dumpsys activity activities", check=False)
        m = re.search(r"(?:topResumedActivity|mResumedActivity|ResumedActivity)[=:].*? (\S+/\S+)", out)
        return m[1] if m else ""

    def task(self, of: str = "") -> list[str]:
        """The app's own activities and the others in the same task, from the
        top one down, without any that is just closing."""
        found = [(name, task) for _, name, task in self._activities()]
        mine = {task for name, task in found if name.startswith(f"{of or self.package}/")}
        return [name for name, task in found if task in mine]

    def copies(self) -> set[str]:
        """Android's own names for each copy of the app's window."""
        return {copy for copy, name, _ in self._activities() if name.startswith(f"{self.package}/")}

    def _activities(self) -> list[tuple[str, str, str]]:
        out = self.sh("dumpsys activity activities", check=False)
        return [(copy, name, task) for copy, name, task, closing in re.findall(r"Hist +#\d+: ActivityRecord\{(\S+) u\d+ (\S+/\S+) t(\d+)( f)?", out) if not closing]

    # ---- the clock
    def set_clock(self, when: datetime) -> None:
        if self.container:
            return
        self.sh("settings put global auto_time 0; settings put global auto_time_zone 0")
        utc = when.astimezone(timezone.utc)
        self.sh(f"date -u {utc:%m%d%H%M%Y.%S}")
        self.sh("am broadcast -a android.intent.action.TIME_SET > /dev/null 2>&1", check=False)
        now = int(self.sh("date +%s"))
        if abs(now - utc.timestamp()) > 20:
            raise PhoneError(f"the clock says {now}, not {utc:%Y-%m-%d %H:%M}")

    def set_zone(self, name: str = "Asia/Dhaka") -> None:
        if self.api >= 30:
            self.sh(f"cmd alarm set-timezone {name}", check=False)
        else:
            self.sh(f"service call alarm 3 s16 {name}", check=False)
        if self.sh("getprop persist.sys.timezone") != name:
            self.sh(f"setprop persist.sys.timezone {name}")

    # ---- notices
    def notices(self) -> str:
        """The app's notices that are showing, as Android keeps them. Its report
        goes on with other lists: of notices just being put up, and of those
        that are gone."""
        out = self.sh("dumpsys notification --noredact", check=False)
        part = out.split("Notification List:", 1)[-1].split("Enqueued Notification List:", 1)[0]
        kept, depth = [], None
        for line in part.splitlines():
            now = len(line) - len(line.lstrip())
            if line.lstrip().startswith("NotificationRecord("):
                depth = now if f"pkg={self.package} " in line else None
            elif line.strip() and depth is not None and now <= depth:
                depth = None
            if depth is not None:
                kept.append(line)
        return "\n".join(kept)

    def show_notices(self) -> None:
        self.sh("cmd statusbar expand-notifications" if self.api >= 26 else "service call statusbar 1", check=False)
        time.sleep(2)

    def hide_notices(self) -> None:
        self.sh("cmd statusbar collapse" if self.api >= 26 else "service call statusbar 2", check=False)
        time.sleep(1)

    def keep_switches_shut(self, shut: bool) -> None:
        """Whether a swipe from the top can't pull down Android's notices and
        switches. Older Androids know no such order."""
        if self.api >= 29:
            self.sh("cmd statusbar send-disable-flag" + (" statusbar-expansion" if shut else ""), check=False)

    def alarms(self) -> list[str]:
        """The app's alarms that are set: "RTC_WAKEUP #3: Alarm{… when … package}".
        Newer Androids also list the alarms that were taken away, and why."""
        out = self.sh("dumpsys alarm", check=False)
        mine = re.compile(rf"\s*RTC(_WAKEUP)? #\d+: Alarm\{{.*\b{re.escape(self.package)}\}}")
        return [ln.strip() for ln in out.splitlines() if mine.match(ln)]

    def may_ring_exactly(self, may: str) -> None:
        """Lets the app's alarms ring to the minute ("allow"), or not, as on
        most phones ("default"). Android ends an app that loses this right, but
        only after a second on a phone just switched on: that hit the app that
        had been opened meanwhile (Android 17, 22 December 2026)."""

        def lost() -> int:
            return self.adb("logcat", "-d", "-s", "AlarmManager", check=False).count("lost permission to set exact alarms")

        before = lost()
        self.sh(f"appops set {self.package} SCHEDULE_EXACT_ALARM {may}")
        end = time.monotonic() + 20
        while may == "default" and lost() <= before and time.monotonic() < end:
            time.sleep(0.5)
        time.sleep(1)

    def jobs(self) -> list[int]:
        """The numbers of the background checks Android has planned for the app."""
        out = self.sh("dumpsys jobscheduler", check=False)
        return sorted({int(m[1]) for m in re.finditer(rf"JOB \S*?u0a\d+/(\d+): .*{re.escape(self.package)}/androidx\.work", out)})

    def run_job(self, number: int) -> str:
        """Has Android run a planned check now. Android 7 lets the shell's user
        (2000) ask for that, but not root."""
        space = "-n androidx.work.systemjobscheduler " if self.api >= 34 else ""
        user = "su 2000 " if self.api < 26 else ""
        return self.sh(f"{user}cmd jobscheduler run -f {space}{self.package} {number}", check=False)

    # ---- the phone's diary
    def clear_log(self) -> None:
        self.adb("logcat", "-c", check=False)

    def report(self, name: str) -> None:
        """What Android says about its notices, alarms and planned work, its
        diary since the last failed step and how the last crash went, to read
        later."""
        texts = {part.split()[0]: self.sh(f"dumpsys {part}", check=False) for part in ("notification --noredact", "alarm", "jobscheduler")}
        texts["log"] = self.adb("logcat", "-d", "-v", "threadtime", check=False, timeout=90)
        if "Fatal signal" in texts["log"]:
            texts["crash"] = self.sh("cat $(ls -t /data/tombstones/tombstone_* | grep -v pb | head -1)", check=False)
        for part, text in texts.items():
            (self.out / f"FAILED-{name}-{part}.txt").write_text(text, encoding="utf-8")

    # Flutter's drawing engine tries out what the graphics driver can do. And
    # it puts right a frame that the phone dates some microseconds, here less
    # than 10,000, before the last one (BeginFrame in platform_configuration.cc).
    _HARMLESS = re.compile(r"impeller/toolkit/egl/.*EGL Error: Success|Reported frame time is older than the last one; clamping\. \d+ < \d+ ~= \d{1,4}\s*$")
    # An error in building a page: Flutter draws a grey box there, goes on, and
    # in a release build writes only an ordinary message with the stack. The app
    # itself writes none.
    _CAUGHT = re.compile(r"I/flutter\s*\(.*(\*\*\* \*\*\* \*\*\*|#0 {2,}|Another exception was thrown)")

    def trouble(self) -> list[str]:
        """Crashes, errors Flutter reports, and 'not responding'."""
        log = self.adb("logcat", "-d", "-v", "brief", check=False, timeout=90)
        bad = []
        lines = log.splitlines()
        for i, ln in enumerate(lines):
            near = "\n".join(lines[i:i + 14])
            # Android's own programs crash too, on an emulator. Each crash
            # names its process: Java's right after, a native one like this
            # (the end of the name, if Android wrote no report).
            if (
                f">>> {self.package} <<<" in ln
                or ("FATAL EXCEPTION" in ln and f"Process: {self.package}," in near)
                or ("Fatal signal" in ln and f"({self.package[-15:]})" in ln)
            ):
                bad.append(near)
            elif self._CAUGHT.search(ln):
                bad.append("\n".join(lines[max(0, i - 3) : i + 8]))
            elif self._HARMLESS.search(ln):
                continue
            elif re.match(r"E/flutter\s*\(", ln) or f"ANR in {self.package}" in ln:
                bad.append("\n".join(lines[i:i + 8]))
        return bad
