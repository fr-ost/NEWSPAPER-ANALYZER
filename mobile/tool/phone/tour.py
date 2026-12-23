"""Uses the app on a real Android system the way a reader would, from the first
start to the next morning's notification, and looks for crashes on the way.

    python3 tour.py APK_FOLDER OUT_FOLDER [STEP ...]

APK_FOLDER has emulator-1.apk and emulator-2.apk (the same app, the second
with a higher number), both reading the feed this script serves, and phone.apk
as it is handed out. OUT_FOLDER gets a picture of every step. With STEPs, only
those run after the first start; straight-in among them leaves the welcome out.
Ends with an error if a step failed: with 3 if that was because the phone's own
system had crashed, which says nothing about the app, else with 1.
"""

from __future__ import annotations

import json
import re
import sys
import tempfile
import time
import traceback
from datetime import date, datetime, timedelta
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
from feed import NEW_HEADLINE, Feed  # noqa: E402
from phone import DHAKA, Node, Phone, PhoneError, norm  # noqa: E402
from words import words  # noqa: E402

PACKAGE = "net.shahriarahmed.bcsdailynews.trial"
ACTIVITY = "net.shahriarahmed.bcsdailynews.MainActivity"
S = words()

# What needs a phone with a real browser, a clock and a network of its own, that
# can be restarted: not one in a container.
OWN = {"links", "back-by-icon", "update-under-a-source", "offline", "morning-alarm", "background-check", "tap-notice", "new-edition", "evening", "restart", "new-phone"}


def check(ok: object, says: str) -> None:
    if not ok:
        raise PhoneError(says)


def address(story: dict) -> str:
    """What the app shows of a story's first source, whose name it shortens."""
    return urlsplit(story["sources"][0]["url"]).hostname.removeprefix("www.")


class Tour:
    def __init__(self, apks: Path, out: Path, only: list[str]):
        self.apks, self.out, self.only = apks, out, only
        self.phone = Phone(PACKAGE, out)
        self.feed = Feed(Path(__file__).resolve().parents[2] / "assets" / "seed" / "editions.json")
        self.newest = self.feed.edition(self.feed.newest)
        # The second story, or the only one: some days have no more.
        self.other = self.newest["stories"][:2][-1]
        # The morning after the newest edition in the app.
        self.day = date.fromisoformat(self.newest["date"]) + timedelta(days=1)
        self.failed: list[str] = []
        self.names: set[str] = set()

    def at(self, hour: int, minute: int = 0, second: int = 0, days: int = 0) -> datetime:
        d = self.day + timedelta(days=days)
        return datetime(d.year, d.month, d.day, hour, minute, second, tzinfo=DHAKA)

    def step(self, name: str, what, needs: bool = False) -> None:
        """Runs one step; a failed one is noted and photographed, and the tour
        goes on, unless everything after it [needs] it."""
        self.names.add(name)
        if self.only and not needs and name not in self.only:
            return
        if self.phone.container and name in OWN:
            return
        began, wrong = time.monotonic(), []
        for part in (what, self.no_trouble):
            try:
                part()
            except Exception as exc:
                wrong.append(str(exc) if isinstance(exc, PhoneError) else traceback.format_exc())
        took = f"{name} ({time.monotonic() - began:.0f} s)"
        if not wrong:
            print(f"ok    {took}", flush=True)
            return
        # Nor may a second try on another phone hide what failed before that.
        if not self.failed and (how := self.phone.crashed()):
            print(f"CRASH {took}", *wrong, sep="\n      ")
            print(f"::warning::In the step {name} the test phone's own system crashed, not the app: {how}", flush=True)
            raise SystemExit(3)
        self.failed.append(name)
        print(f"FAIL  {took}", *wrong, sep="\n      ", flush=True)
        try:
            self.phone.shot(f"FAILED-{name}")
            self.phone.report(name)
            self.phone.clear_log()
            self.phone.hide_notices()  # or they lie over the next step's pages
        except Exception:
            pass
        if needs:
            raise SystemExit(1)

    def no_trouble(self) -> None:
        bad = self.phone.trouble()
        check(not bad, "in the phone's log:\n" + "\n".join(bad))

    # ---- getting about
    def tab(self, name: str) -> None:
        """To one of the four pages, from wherever the app is."""
        p, label = self.phone, f"{S[name]}, ট্যাব"
        for _ in range(8):
            if PACKAGE not in p.top():
                p.start(ACTIVITY)
                p.wait_for_app()
            node = p.find(label)
            if node:
                p.tap(node)
                return
            p.back()
        raise PhoneError(f"no way to the page {S[name]}")

    def top_of(self, name: str) -> None:
        """The same, at the top of the page."""
        self.tab(name)
        self.phone.tap(f"{S[name]}, ট্যাব")
        time.sleep(0.6)

    def in_front(self, right, says: str) -> str:
        """Waits until the app in front is the right one."""
        end = time.monotonic() + 15
        while not (top := self.phone.top()) or not right(top.split("/")[0]):
            check(time.monotonic() < end, f"{says}; in front: {top}")
            time.sleep(0.5)
        return top

    def left_the_app(self, what: str) -> str:
        """For another one, whose name it returns."""
        top = self.in_front(lambda app: app != PACKAGE, f"{what} opened nothing")
        print(f"      {what}: {top}")
        return top.split("/")[0]

    def come_back(self) -> None:
        for _ in range(6):
            if PACKAGE in self.phone.top():
                return
            self.phone.back()
        self.phone.start(ACTIVITY)
        self.phone.wait_for_app()

    def through(self, name: str, most: int = 12) -> str:
        """Pictures of a whole page, and all it says."""
        p, said, before = self.phone, [], None
        for i in range(most):
            nodes = p.nodes()
            now = [(n.label, n.box) for n in nodes]
            if now == before:
                break
            before = now
            said += [n.label for n in nodes if n.label]
            p.shot(f"{name}-{i + 1}")
            p.scroll(share=0.6)
        return norm("\n".join(said))

    # ---- the first start
    def install(self) -> None:
        p = self.phone
        p.root()
        p.set_zone()
        p.set_clock(self.at(7, 30))
        p.browser_in_use()
        p.clear_log()
        p.install(str(self.apks / "emulator-1.apk"))

    def first_start(self) -> None:
        p = self.phone
        took = p.start(ACTIVITY)
        p.wait(S["onb1"], 40)
        print(f"      first picture after {took} ms")
        said = self.through("welcome", 5)
        for w in ("onbNotGov", "onbAi"):
            check(norm(S[w]) in said, f"the welcome doesn't say: {S[w]}")
        if p.api >= 33:
            p.tap(S["onbAllow"])
            p.tap(p.wait_exactly("Allow", 15))
        else:
            # Asked for too where the phone was slow to say that nothing is needed; it leads to the same place.
            p.tap(p.find(S["onbStart"], clickable=True) or p.wait(S["onbAllow"], clickable=True))
        p.wait(f"{S['tabToday']}, ট্যাব", 20)
        p.wait(self.newest["stories"][0]["headline"])

    def straight_in(self) -> None:
        """Past the welcome, as if it had been answered."""
        p, home = self.phone, f"/data/data/{PACKAGE}"
        if p.api >= 33:
            p.sh(f"pm grant {PACKAGE} android.permission.POST_NOTIFICATIONS")
        p.start(ACTIVITY)
        time.sleep(5)
        p.stop()
        with tempfile.NamedTemporaryFile("w", suffix=".xml") as f:
            f.write("<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map><boolean name=\"flutter.welcomed\" value=\"true\" /></map>\n")
            f.flush()
            p.adb("push", f.name, "/data/local/tmp/settings.xml")
        file = f"{home}/shared_prefs/FlutterSharedPreferences.xml"
        p.sh(f"mkdir -p {home}/shared_prefs; cat /data/local/tmp/settings.xml > {file}; chown -R $(stat -c %u:%g {home}) {home}/shared_prefs; chmod 660 {file}; restorecon -R {home}/shared_prefs")
        p.start(ACTIVITY)
        p.wait(f"{S['tabToday']}, ট্যাব", 40)
        p.shot("straight-in")

    # ---- reading
    def today(self) -> None:
        self.top_of("tabToday")
        said = self.through("today", 6)
        for s in self.newest["stories"]:
            check(norm(s["headline"]) in said, f"not on the page: {s['headline']}")
        check(norm(S["streakTitle"]) in said or norm(S["streakZero"]) in said, "the days in a row are missing")

    def reader(self) -> None:
        p, story = self.phone, self.newest["stories"][0]
        self.top_of("tabToday")
        p.tap(story["headline"])
        p.wait(S["secWhat"])
        said = self.through("story", 10)
        check(address(story) in said, "no source under the story")
        p.scroll_to(S["secWritten"], down=False)
        p.tap(S["secWritten"])
        said = self.through("story-written", 10)
        check(norm(S["secPoints"]) in said, "the part for the written test didn't open")
        p.scroll_to(S["secWritten"], down=False)
        p.tap(S["secWritten"])
        # On to the next story, by its row at the end and by a swipe.
        if len(self.newest["stories"]) > 2:
            p.scroll_to(S["storyNext"])
            p.tap(self.newest["stories"][1]["headline"])
            p.wait(self.newest["stories"][1]["headline"])
            p.swipe_sideways()
            p.wait(self.newest["stories"][2]["headline"])
            p.shot("story-3")
            p.swipe_sideways(onward=False)
            p.wait(self.newest["stories"][1]["headline"])
        p.back()
        p.wait(f"{S['tabToday']}, ট্যাব")
        p.shot("today-after-reading")

    def links(self) -> None:
        """A source opens in the browser, sharing in the phone's own sheet, and
        the way back leads to the same story."""
        p, story = self.phone, self.newest["stories"][0]
        self.top_of("tabToday")
        self.to_a_source(story)
        p.shot("source-in-browser")
        self.come_back()
        p.wait(address(story), clickable=True)
        p.tap(p.scroll_to(S["btnShare"], clickable=True))
        self.left_the_app("sharing a story")
        p.shot("share-sheet")
        self.come_back()
        p.scroll_to(S["btnShare"], clickable=True)

    def to_a_source(self, story: dict) -> str:
        """From the front page to its first story and on to the source, in
        another app, whose name it returns."""
        p = self.phone
        p.tap(story["headline"])
        p.wait(S["secWhat"])
        p.tap(p.scroll_to(address(story), clickable=True))
        browser = self.left_the_app("a source")
        # Chrome begins without a window: the Back button would be the app's.
        time.sleep(3)
        return browser

    def came_back(self) -> None:
        """Android ended the app while the reader was in the browser."""
        p, story = self.phone, self.other
        self.top_of("tabToday")
        p.tap(p.scroll_to(story["headline"]))
        p.wait(S["secWhat"])
        self.ended_by_android()
        p.wait(story["headline"], 40)
        p.wait(S["secWhat"])
        p.shot("restored-story")

    def answered_tap(self) -> None:
        """A tap on the morning's notice opened the app, and Android ended it
        later: the way back leads to the page the reader was on, not once more
        to what the notice was about."""
        p, story = self.phone, self.other
        self.by_a_notice()
        p.tap(p.scroll_to(story["headline"]))
        p.wait(S["secWhat"])
        self.ended_by_android()
        p.wait(S["secWhat"], 40)
        time.sleep(3)
        check(p.find(S["secWhat"]), "the notice was answered a second time")
        p.shot("back-after-a-notice")

    def by_a_notice(self) -> None:
        """Opens the closed app as a tap on the morning's notice does."""
        self.phone.stop()
        self.tap_on_the_mornings()

    def tap_on_the_mornings(self) -> None:
        self.phone.sh(f"am start -n {PACKAGE}/{ACTIVITY} -a SELECT_NOTIFICATION --ei notificationId 1 --es payload today")
        self.phone.wait_for_app()

    def back_by_icon(self) -> None:
        """A tap on a notice opened the app, and the reader left it at a story's
        source. The app's icon leads back to the source, and Back from there to
        the story. To Android the icon is another start than the notice, and by
        itself it would lay the app over the source a second time."""
        p, story = self.phone, self.newest["stories"][0]
        self.by_a_notice()
        browser = self.to_a_source(story)
        check(p.task()[0].startswith(f"{browser}/"), "the browser opened apart from the app, not on top of it: with its pages for a first start?")
        p.home()
        self.in_front(lambda app: app != browser, "the Home button did nothing")
        # As the phone's home screen does it.
        p.sh(f"am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n {PACKAGE}/{ACTIVITY}")
        self.in_front(lambda app: app == browser, "the icon doesn't lead back to the source")
        time.sleep(3)
        p.shot("back-by-the-icon")
        task = p.task()
        # First, or the browser would stay in front of the next steps.
        self.come_back()
        check(task[0].startswith(f"{browser}/") and task.count(f"{PACKAGE}/{ACTIVITY}") == 1, f"the app's task wasn't the source on top of one copy of the app: {task}")
        p.wait(address(story), clickable=True)

    def ended_by_android(self) -> None:
        """The reader leaves, Android needs the memory, and the reader comes
        back from the list of recent apps, with the state Android has kept."""
        self.phone.kill()
        self.phone.start(ACTIVITY)

    def quiz(self) -> None:
        p, questions = self.phone, self.newest["mcqs"]
        if not questions:
            return print("      left out: the newest edition has no question")
        self.top_of("tabToday")
        p.tap(p.scroll_to(S["endStart"], clickable=True))
        for i, q in enumerate(questions):
            p.wait(q["question"])
            if i == 0:
                p.shot("quiz-open")
            time.sleep(0.6)
            last = i == len(questions) - 1
            if last and len(questions) > 1:
                p.tap(S["quizBlank"])
            else:
                p.tap(p.scroll_to(f"উত্তর {'কখগঘ'[i % 4]}: "))
            button = p.wait(S["quizResult"] if last else S["quizNext"], clickable=True)
            p.shot(f"quiz-{i + 1}-answered")
            if i == 0:
                # A call comes in, and Android ends the app: the answer is
                # kept, and the reader is back at the same question.
                self.ended_by_android()
                p.wait(q["question"], 40)
                button = p.wait(S["quizResult"] if last else S["quizNext"], clickable=True)
                p.shot("quiz-after-the-call")
            p.tap(button)
        p.wait(S["resReview"])
        said = self.through("result", 4)
        check(norm(S["resRule"]) in said, "the result doesn't explain the marks")
        p.scroll_to(S["resReview"], down=False)
        p.tap(S["resReview"])
        # The word "explanation" is on the result too, the way to the question
        # before only on a solved one.
        p.wait(S["quizPrev"])
        nodes = p.nodes()
        asked = next((q for q in questions if p.find(q["question"], nodes)), None)
        check(asked, "none of the questions to look back at")
        p.scroll_to(asked["explanation"][:40])
        p.shot("quiz-looking-back")
        p.back()

    def newest_quiz(self) -> Node:
        """Its row on the practice page: called today's on that very day, and
        else by the day."""
        p, day = self.phone, " ".join(self.newest["date_bn"].split()[:2])
        return p.find(S["quizToday"], clickable=True) or p.scroll_to(day, clickable=True)

    def share_result(self) -> None:
        p = self.phone
        if not self.newest["mcqs"]:
            return print("      left out: the newest edition has no question")
        self.tab("tabPractice")
        p.shot("practice")
        p.tap(self.newest_quiz())
        p.wait(S["resReview"])
        right = max((n for n in p.nodes() if n.clickable and n.middle[1] < p.height * 0.12), key=lambda n: n.middle[0], default=None)
        check(right and right.middle[0] > p.width * 0.7, "no button to share at the top right")
        p.tap(right)
        self.left_the_app("sharing the result")
        time.sleep(1)
        p.shot("share-result")
        self.come_back()
        # The picture itself, as the other app gets it.
        for path in p.sh("find /data/data/%s/cache -name '*.png' 2>/dev/null" % PACKAGE, check=False).split():
            (self.out / f"shared-{Path(path).name}").write_bytes(p.file(path))

    def practice(self) -> None:
        p = self.phone
        self.top_of("tabPractice")
        for name, word in (("daily", "pracDaily"), ("weekly", "pracWeekly"), ("monthly", "pracMonthly")):
            p.tap(S[word])
            time.sleep(0.5)
            p.shot(f"practice-{name}")
        month = p.find(self.newest["date_bn"].split()[1], [n for n in p.nodes() if n.clickable])
        check(month, "no month to revise")
        p.tap(month)
        p.wait(S["monthlyNote"])
        self.through("month", 4)
        p.back()
        p.tap(S["pracWeekly"])
        week = p.find("প্রশ্ন", [n for n in p.nodes() if n.clickable and n.middle[1] > p.height * 0.2])
        check(week, "no week to revise")
        p.tap(week)
        p.wait(S["todayWeekly"])
        said = self.through("week", 6)
        check(norm(S["secGk"]) in said, "the week has nothing but its headlines")
        p.back()

    def archive(self) -> None:
        p = self.phone
        self.top_of("tabArchive")
        p.shot("archive")
        p.scroll()
        p.shot("archive-2")
        self.top_of("tabArchive")
        field = p.field(S["archHint"])
        p.tap(field)
        # adb can only type Latin letters; the numbers count as Bengali ones.
        p.type("2026")
        time.sleep(1.5)
        p.shot("archive-search")
        p.back()
        said = p.text()
        check("খবরে পাওয়া" in norm(said), "the search found nothing")
        # Back leaves the search before it leaves the page.
        p.back()
        p.field(S["archHint"])
        p.wait(self.newest["stories"][0]["headline"])
        p.shot("archive-after-search")
        self.top_of("tabArchive")
        chips = sorted((n for n in p.nodes() if n.clickable and p.height * 0.1 < n.middle[1] < p.height * 0.4 and n.label), key=lambda n: (n.middle[1], n.middle[0]))
        subject = next((n for n in chips if "বাংলাদেশ" in n.label), None)
        check(subject, "no row of subjects: " + " | ".join(norm(n.label)[:30] for n in chips))
        p.tap(subject)
        time.sleep(1)
        p.shot("archive-subject")

    # ---- the reader's own pages
    def me(self) -> None:
        self.top_of("tabMe")
        said = self.through("me", 4)
        for w in ("meSettings", "meAbout", "meDeveloper"):
            check(norm(S[w]) in said, f"no way to {S[w]}")

    def developer(self) -> None:
        p = self.phone
        self.top_of("tabMe")
        p.tap(p.scroll_to(S["meDeveloper"], clickable=True))
        p.wait("Shahriar Ahmed")
        said = self.through("developer", 10)
        for w in ("Unique Labs", "shahriar.bmb@gmail.com", "shahriarahmed.net", "igfrostt", "Journal of Molecular Structure", "UnfollowX Pro", "UniqueFarm", "ORCID"):
            check(w in said, f"the developer's page doesn't say {w}")
        p.back()

    def about(self) -> None:
        p = self.phone
        self.top_of("tabMe")
        p.tap(p.scroll_to(S["meAbout"], clickable=True))
        p.wait(S["appName"])
        said = self.through("about", 8)
        check(norm(S["aboutNotGov"]) in said, "the page about the app doesn't say that it isn't the government's")
        p.back()

    def settings(self) -> None:
        p = self.phone
        self.top_of("tabMe")
        p.tap(p.scroll_to(S["meSettings"], clickable=True))
        p.wait(S["setTheme"])
        self.through("settings", 5)
        for word, name in (("setPrivacy", "privacy"), ("aboutContact", "contact"), ("setLicences", "licences")):
            p.scroll_to(S[word], down=False) if p.find(S[word]) is None else None
            p.tap(p.scroll_to(S[word], clickable=True))
            time.sleep(1.5)
            self.through(name, 3)
            p.back()
        p.tap(p.scroll_to(S["setNotifHelp"], down=False, clickable=True))
        p.wait(S["help1"])
        self.through("help", 3)
        p.back()

    def dark(self) -> None:
        p = self.phone
        self.top_of("tabMe")
        p.tap(p.scroll_to(S["meSettings"], clickable=True))
        p.tap(S["setTheme"])
        p.tap(S["setThemeDark"])
        time.sleep(1)
        p.shot("settings-dark")
        p.back()
        for t in ("tabToday", "tabPractice", "tabArchive", "tabMe"):
            self.top_of(t)
            p.shot(f"dark-{t[3:].lower()}")
        self.dark_edges("a tab")
        if p.api >= 31:
            # Android draws its launch screen for the app in the same theme.
            seen = re.findall(r"CurrentConfiguration=\{([^}]*)\}", p.sh(f"dumpsys activity {PACKAGE}/{ACTIVITY}; dumpsys activity activities | grep -A 40 {PACKAGE}", check=False))
            print("      told to Android: " + ("the dark theme" if any(" night " in f"{c} " for c in seen) else f"not the dark theme: {seen[:1]}"))
        self.top_of("tabToday")
        p.tap(self.newest["stories"][0]["headline"])
        p.wait(S["secWhat"])
        p.shot("dark-story")
        self.dark_edges("a story")
        p.back()
        self.tab("tabMe")
        p.tap(p.scroll_to(S["meSettings"], clickable=True))
        p.tap(S["setTheme"])
        p.tap(S["setThemeSystem"])
        p.back()

    def dark_edges(self, page: str) -> None:
        """The phone's own theme is the light one. Its bars are not to show it."""
        seen = self.phone.picture()
        for edge, y in (("top", 0.0), ("lower edge", 1.0)):
            light = sum(seen.at(0.01, y)) / 765
            check(light < 0.35, f"the {edge} of {page} is light ({light:.2f}) in the dark theme")

    def buttons(self) -> None:
        """Three buttons in place of the line for gestures. From Android 15 on
        they lie over the app, whose words are to end above them."""
        p = self.phone
        if p.api < 35:
            print("      left out: this Android keeps them apart itself")
            return
        bars = "cmd overlay enable-exclusive --category com.android.internal.systemui.navbar."
        try:
            p.sh(bars + "threebutton")
            time.sleep(4)
            p.stop()
            p.start(ACTIVITY)
            p.wait_for_app()
            self.top_of("tabToday")
            p.shot("buttons-today")
            p.tap(self.newest["stories"][0]["headline"])
            p.wait(S["secWhat"])
            p.scroll()
            p.shot("buttons-story")
            seen = p.picture()
            # Where the lines of a story begin, left of the first button.
            strip = {seen.at(x / 100, 1 - y / seen.height) for x in range(6, 18) for y in range(4, 90, 4)}
            check(len(strip) == 1, "the words of a story run on below the phone's buttons")
            # What else reaches the lower edge: a sheet, and a question's buttons.
            top = sorted((n for n in p.nodes() if n.clickable and n.middle[1] < p.height * 0.12), key=lambda n: n.middle[0])
            p.tap(top[-2])
            p.wait(S["setTextSample"])
            p.shot("buttons-sheet")
            p.back()
            self.tab("tabPractice")
            p.tap(self.newest_quiz())
            time.sleep(1.5)
            p.shot("buttons-quiz")
            p.back()
        finally:
            p.sh(bars + "gestural")
            time.sleep(4)
        p.stop()
        p.start(ACTIVITY)
        p.wait_for_app()

    def large(self) -> None:
        """The phone's own largest text, and the phone held sideways."""
        p = self.phone
        self.top_of("tabToday")
        lead = self.newest["stories"][0]["headline"]
        before = p.wait(lead).area
        p.sh("settings put system font_scale 1.3")
        time.sleep(1)
        try:
            check(p.wait(lead).area > before, "the text grew, but not its place on the page")
            for t in ("tabToday", "tabPractice", "tabArchive", "tabMe"):
                self.top_of(t)
                p.shot(f"large-{t[3:].lower()}")
        finally:
            p.sh("settings put system font_scale 1.0")
        p.sh("settings put system accelerometer_rotation 0; settings put system user_rotation 1")
        time.sleep(2)
        try:
            p.shot("sideways")
        finally:
            p.sh("settings put system user_rotation 0")
            time.sleep(2)

    # ---- the PDF
    def pdf(self) -> None:
        p = self.phone
        self.top_of("tabToday")
        self.pdf_sheet()
        p.shot("pdf-ready")
        made = p.sh(f"ls /data/data/{PACKAGE}/cache/pdf").split()
        check(made, "no PDF in the app's folder")
        (self.out / made[0]).write_bytes(p.file(f"/data/data/{PACKAGE}/cache/pdf/{made[0]}"))
        check((self.out / made[0]).read_bytes().startswith(b"%PDF"), "it is no PDF")
        for more in (2, 1, 0):
            if self.save_pdf():
                break
            check(more, "the app doesn't say that the PDF is saved")
            self.pdf_sheet()
        p.shot("pdf-saved")
        # A second one has a longer name.
        saved = min(p.sh("find /sdcard/ -name 'Prattohik-*.pdf' 2>/dev/null", check=False).splitlines(), key=len, default="")
        check(saved, "the PDF is not among the phone's files")
        size = int(p.sh(f"stat -c %s '{saved}'"))
        check(size == (self.out / made[0]).stat().st_size, f"the saved PDF has {size} bytes")
        # The sheet has gone by itself.
        p.wait(f"{S['tabToday']}, ট্যাব")

    def pdf_sheet(self) -> None:
        p = self.phone
        p.tap(p.scroll_to(S["todayPdf"], clickable=True))
        p.wait(S["pdfSave"], 60, clickable=True)

    def save_pdf(self) -> bool:
        """From the open sheet to the phone's files. The app's word that it is
        done stays for three seconds, in which the screen can be read twice at
        best; False if it was not seen (Android 11, 22 December 2026: the first
        reading had a gap, the second came too late)."""
        p = self.phone
        p.tap(S["pdfSave"])
        self.left_the_app("saving the PDF")
        time.sleep(1.5)
        p.shot("pdf-choose-a-place")
        p.keyboard_away()
        save = p.wait_exactly("SAVE", 20)
        if not save.enabled:
            # Android 7 shows the last files, among which nothing can be put.
            menu = min((n for n in p.nodes() if n.clickable and n.middle[1] < p.height * 0.12), key=lambda n: n.middle[0])
            p.tap(menu)
            p.tap(p.wait_exactly("Downloads"))
            time.sleep(1)
            p.keyboard_away()
            save = p.wait_exactly("SAVE")
        p.tap(save)
        end = time.monotonic() + 40
        while not p.find(S["pdfSaved"], nodes := p.nodes()):
            if p.find(f"{S['tabToday']}, ট্যাব", nodes) and time.monotonic() > end - 30:
                return False
            check(time.monotonic() < end, f"the PDF isn't being saved; in front: {p.top()}")
            # On Android 7 the button still moves while the keyboard goes.
            again = next((n for n in nodes if n.label.lower() == "save" and n.enabled), None)
            if again and PACKAGE not in p.top():
                p.tap(again)
        return True

    # ---- without the internet, and after an update
    def offline(self) -> None:
        p = self.phone
        p.network(False)
        try:
            time.sleep(2)
            p.stop()
            p.start(ACTIVITY)
            p.wait_for_app()
            self.top_of("tabToday")
            p.wait(self.newest["stories"][0]["headline"])
            p.shot("offline-today")
            p.scroll(down=False, share=0.7)
            time.sleep(2)
            p.shot("offline-pulled")
            self.top_of("tabArchive")
            p.shot("offline-archive")
            asked = len(self.feed.asked)
        finally:
            p.network(True)
        # The open app looks by itself once there is a connection again.
        end = time.monotonic() + 60
        while len(self.feed.asked) == asked:
            check(time.monotonic() < end, "the open app did not notice the connection")
            time.sleep(1)

    def update(self) -> None:
        p = self.phone
        p.home()
        p.install("-r", str(self.apks / "emulator-2.apk"))
        time.sleep(3)
        self.alarms_set("the morning alarm is gone after an update")
        p.start(ACTIVITY)
        p.wait(f"{S['tabToday']}, ট্যাব", 40)
        p.shot("after-update")

    def update_under_a_source(self) -> None:
        """An update while a source lies open over the app: Android takes the app
        away from under it. A tap on a notice then lays the app over the source,
        where it must stay, and not take itself for a second copy."""
        p, story = self.phone, self.newest["stories"][0]
        self.top_of("tabToday")
        browser = self.to_a_source(story)
        check(p.task()[0].startswith(f"{browser}/"), "the browser opened apart from the app, not on top of it")
        p.home()
        self.in_front(lambda app: app != browser, "the Home button did nothing")
        p.install("-r", str(self.apks / "emulator-2.apk"))
        time.sleep(3)
        print(f"      left after the update: {p.task(browser)}")
        self.tap_on_the_mornings()
        p.wait(story["headline"], 40)
        copies = set()
        for _ in range(4):
            copies |= p.copies()
            time.sleep(1.5)
        check(len(copies) == 1, f"the app starts itself again and again: {len(copies)} copies within six seconds")
        self.in_front(lambda app: app == PACKAGE, "the app didn't stay")
        p.shot("updated-under-a-source")
        p.sh(f"am force-stop {browser}", check=False)

    # ---- the morning
    def alarms_set(self, otherwise: str) -> list[str]:
        """The app's alarms, which a slow phone sets a little later."""
        end = time.monotonic() + 60
        while not (now := self.phone.alarms()):
            check(time.monotonic() < end, otherwise)
            time.sleep(1)
        return now

    def morning_alarm(self) -> None:
        """At 8:05, with the app closed and no new edition out yet."""
        p = self.phone
        if p.api >= 31:
            p.may_ring_exactly("allow")
        p.set_clock(self.at(7, 40))
        p.stop()
        p.start(ACTIVITY)
        p.wait_for_app()
        time.sleep(3)
        print("      " + "\n      ".join(self.alarms_set("no alarm is set")))
        p.kill()
        check(not p.notices(), "there is a notice already")
        p.set_clock(self.at(8, 4, 40))
        self.wait_for_notice(S["notifLocalTitle"], 60)
        p.show_notices()
        p.shot("morning-alarm")
        p.hide_notices()

    def wait_for_notice(self, words: str, seconds: float) -> str:
        end = time.monotonic() + seconds
        while True:
            now = self.phone.notices()
            if words in now:
                return now
            check(time.monotonic() < end, f"no notice “{words}”; there is: {now[:800] or 'none'}")
            time.sleep(1)

    def background_check(self) -> None:
        """The edition comes out; the check finds it with the app closed, and
        its headline takes the place of the alarm's text."""
        p = self.phone
        self.feed.publish(self.day)
        jobs = p.jobs()
        check(jobs, "Android has no background check planned")
        print(f"      checks planned: {jobs}")
        for j in jobs:
            print(f"      {p.run_job(j)}")
        now = self.wait_for_notice(NEW_HEADLINE[:20], 60)
        # Android may list one notice twice; two have two keys.
        keys = {k for k in re.findall(r"key=(\S+?):? ", now) if f"|{PACKAGE}|" in k}
        check(len(keys) == 1, f"there are {len(keys)} notices: {keys or now[:600]}")
        p.show_notices()
        p.shot("morning-headline")
        p.hide_notices()

    def tap_notice(self) -> None:
        """A tap starts the app at that edition."""
        p = self.phone
        p.kill()
        p.show_notices()
        p.tap(p.wait(NEW_HEADLINE[:20]))
        p.wait_for_app()
        p.wait(NEW_HEADLINE, 40)
        time.sleep(2)
        p.shot("from-the-notice")
        check(not p.notices(), "the notice is still there")

    def new_edition(self) -> None:
        """An edition that comes while the app is open."""
        p = self.phone
        self.tab("tabToday")
        p.set_clock(self.at(8, 1, days=1))
        self.feed.publish(self.day + timedelta(days=1), headline="আরেকটি সকালের প্রথম খবর")
        p.home()
        time.sleep(1)
        p.start(ACTIVITY)
        p.wait("আরেকটি সকালের প্রথম খবর", 90)
        p.shot("new-edition-while-open")

    def evening(self) -> None:
        p = self.phone
        self.top_of("tabMe")
        p.tap(p.scroll_to(S["meSettings"], clickable=True))
        p.tap(p.scroll_to(S["setEvening"], clickable=True))
        time.sleep(1.5)
        p.shot("settings-evening")
        p.kill()
        p.set_clock(self.at(20, 59, 40, days=1))
        self.wait_for_notice(S["notifEveningTitle"], 60)
        p.show_notices()
        p.shot("evening-reminder")
        p.tap(p.wait(S["notifEveningTitle"]))
        p.wait_for_app()
        p.wait(S["quizBlank"], 40)
        p.shot("quiz-from-the-reminder")

    def restart(self) -> None:
        """The phone is switched off and on: the alarms are set again without
        the app being opened, where they may ring to the minute and, on
        Android 14 and newer, also where they may not, as on most phones."""
        p = self.phone
        for may in ("allow", "default") if p.api >= 34 else ("",):
            if may:
                p.may_ring_exactly(may)
            p.start(ACTIVITY)
            p.wait_for_app()
            time.sleep(3)
            self.alarms_set(f"no alarm is set, {may or 'as it stands'}")
            p.kill()
            p.reboot()
            self.alarms_set(f"the morning alarm is gone after a restart, {may or 'as it stands'}")

    def forced_stop(self) -> None:
        """After 'Force stop' the next start sets the alarms again."""
        p = self.phone
        p.stop()
        check(not p.alarms(), "Android kept an alarm of a stopped app")
        p.start(ACTIVITY)
        p.wait_for_app()
        time.sleep(3)
        self.alarms_set("no alarm after the next start")

    def monkey(self) -> None:
        """Two thousand random taps and swipes, the same ones every time."""
        p = self.phone
        self.tab("tabToday")
        # They stay in the app. Once they pulled down Android's own switches
        # and turned Bluetooth on, on a phone that has none: its Bluetooth
        # service crashed, and that ends the taps.
        p.keep_switches_shut(True)
        try:
            out = p.sh(f"monkey -p {PACKAGE} -s 20261222 --throttle 40 --pct-syskeys 0 --pct-appswitch 2 --pct-anyevent 0 -v 2000 2>&1 | tail -4", timeout=400, check=False)
        finally:
            p.keep_switches_shut(False)
        print("      " + out.replace("\n", "\n      "))
        check("Monkey finished" in out, "the random taps ended early")
        self.come_back()
        self.tab("tabToday")

    def new_phone(self) -> None:
        """Android's own backup carries what the reader has done to another
        phone, where the editions come from the app again."""
        p = self.phone
        transport = next((t for t in p.sh("bmgr list transports").split() if "LocalTransport" in t), None)
        if not transport:
            print("      left out: this phone has no backup of its own")
            return
        p.home()
        p.sh("bmgr enable true")
        p.sh(f"bmgr transport {transport}")
        out = p.sh(f"bmgr backupnow {PACKAGE}", timeout=180)
        check("Success" in out, f"no backup: {out[-400:]}")
        p.adb("uninstall", PACKAGE)
        p.install(str(self.apks / "emulator-2.apk"))
        print("      " + p.sh(f"bmgr restore 1 {PACKAGE}", timeout=180).replace("\n", "\n      ")[-400:])
        p.start(ACTIVITY)
        p.wait(f"{S['tabToday']}, ট্যাব", 40)
        self.tab("tabMe")
        p.shot("on-a-new-phone")
        # Not the days in a row: since its restart the phone has the true date,
        # and they may have ended by then.
        check(re.search("[০-৯]টি অনুশীলনী শেষ", norm(p.text())), "the finished quiz is gone")

    def real_feed(self) -> None:
        """Over the internet, from GitHub, as on a reader's phone: with this
        Android's certificates and the host's own answers. The oldest edition
        isn't in the app and can only have come that way."""
        p, apk, feed = self.phone, self.apks / "emulator-real.apk", Path(__file__).resolve().parents[3] / "feed" / "v1"
        if not apk.exists() or not (feed / "index.json").exists():
            print("      left out: there is no feed yet")
            return
        keys = [e["key"] for e in json.loads((feed / "index.json").read_text(encoding="utf-8"))["editions"]]
        key = min(keys)
        oldest = json.loads((feed / "editions" / f"{key}.json").read_text(encoding="utf-8"))
        p.adb("uninstall", PACKAGE)
        p.install(str(apk))
        p.set_clock(datetime.now(DHAKA))
        p.network(True)
        self.straight_in()
        self.top_of("tabArchive")
        # One look at the feed brings thirty editions at most.
        due = min(len(keys), sum(k <= self.newest["key"] for k in self.feed.files) + 30)
        end = time.monotonic() + 60
        while not (here := re.search("ফোনে ([০-৯]+)টি", norm(p.text()))) or int(here[1]) < due:
            check(time.monotonic() < end, f"not {due} editions on the phone; the page says: {here and here[0]}")
            time.sleep(0.5)
        p.shot("real-archive")
        p.tap(p.scroll_to(oldest["stories"][0]["headline"], most=60))
        # The list has only the first headline of an edition.
        p.wait(oldest["stories"][0]["what_happened"][:40], 40)
        p.shot("real-feed")
        said = self.through("real-feed", 6)
        for s in oldest["stories"]:
            check(norm(s["headline"]) in said, f"not on the page: {s['headline']}")

    def as_handed_out(self) -> None:
        """The very build that goes to readers, where this phone can run it:
        once with the code for 64 bit phones, once with that for 32 bit."""
        p, apk = self.phone, self.apks / "phone.apk"
        can = p.sh("getprop ro.product.cpu.abilist").split(",")
        kinds = [k for k in ("arm64-v8a", "armeabi-v7a") if k in can and apk.exists()]
        if p.api == 30 and "x86_64" in can:
            # This emulator's translator lacks an instruction that every ARM
            # processor of 64 bit has ("fcvtzu d0, d0").
            kinds = [k for k in kinds if k != "arm64-v8a"]
        if not kinds:
            print(f"      left out: this phone runs only {', '.join(can)}")
        for kind in kinds:
            p.adb("uninstall", PACKAGE, check=False)
            p.install("--abi", kind, str(apk))
            took = p.start(ACTIVITY)
            p.wait(S["onb1"], 90)
            print(f"      {kind}: first picture after {took} ms")
            p.shot(f"as-handed-out-{kind}")

    def run(self) -> int:
        self.step("install", self.install, needs=True)
        if "straight-in" in self.only:
            self.step("straight-in", self.straight_in, needs=True)
        else:
            self.step("first-start", self.first_start, needs=True)
        for name in ("today", "reader", "links", "came_back", "answered_tap", "back_by_icon", "quiz", "share_result", "practice", "archive", "me", "developer", "about", "settings", "dark", "large", "buttons", "pdf",
                     "offline", "update", "update_under_a_source", "morning_alarm", "background_check", "tap_notice", "new_edition", "evening", "forced_stop", "restart", "monkey", "new_phone", "real_feed", "as_handed_out"):  # fmt: skip
            self.step(name.replace("_", "-"), getattr(self, name))
        # A name nobody knows would pass without anything having been tried.
        self.failed += [f"{name} (no such step)" for name in self.only if name not in self.names]
        print(f"{len(self.failed)} step(s) failed" + (": " + ", ".join(self.failed) if self.failed else ""))
        return 1 if self.failed else 0


if __name__ == "__main__":
    sys.exit(Tour(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3:]).run())
