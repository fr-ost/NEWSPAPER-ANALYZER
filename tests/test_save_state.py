"""The workflow's last word (.github/save-state.sh): the state of a run is
saved whatever was pushed while it was working. Tried with real repositories
and a small stand-in for ``python -m app feed``."""

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / ".github" / "save-state.sh"

pytestmark = pytest.mark.skipif(not (shutil.which("bash") and shutil.which("git")), reason="needs bash and git")

# As app/feed.py: each edition of the state, but never over a corrected file,
# and the index from the files that are there.
FEED = """
import json, pathlib
folder = pathlib.Path("feed/editions")
folder.mkdir(parents=True, exist_ok=True)
for key in json.loads(pathlib.Path("state/state.json").read_text())["editions"]:
    path = folder / f"{key}.json"
    if not (path.exists() and json.loads(path.read_text()).get("rev", 1) > 1):
        path.write_text(json.dumps({"key": key}))
pathlib.Path("feed/index.json").write_text(json.dumps([json.loads(p.read_text()) for p in sorted(folder.iterdir())]))
"""

# Lets a push arrive and says it failed, or keeps everything from arriving.
LINE = """#!/bin/sh
case "$1:$(cat "$HOME/line" 2>/dev/null)" in
  push:answer-lost) rm "$HOME/line"; {git} "$@"; exit 1 ;;
  push:down) exit 1 ;;
  fetch:down) rm "$HOME/line"; exit 1 ;;
esac
exec {git} "$@"
"""


class Desk:
    """The repository on GitHub, a run's checkout of it, and somebody else's."""

    def __init__(self, home: Path, feed: bool):
        self.home, self.origin = home, home / "origin.git"
        (home / "bin").mkdir()
        for name, text in {"git": LINE.format(git=shutil.which("git")), "python": f'#!/bin/sh\nexec "{sys.executable}" "$@"\n'}.items():
            (home / "bin" / name).write_text(text)
            (home / "bin" / name).chmod(0o755)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "GITHUB_", "PYTHON"))} | {
            "PATH": f"{home / 'bin'}{os.pathsep}{os.environ['PATH']}", "HOME": str(home), "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "a", "GIT_AUTHOR_EMAIL": "a@example.com", "GIT_COMMITTER_NAME": "a", "GIT_COMMITTER_EMAIL": "a@example.com",
            "GITHUB_REF_NAME": "main", "GITHUB_OUTPUT": str(home / "output"), "SAVE_STATE_PAUSES": "0 0 0", "PYTHONDONTWRITEBYTECODE": "1",
        }
        self.git(home, "init", "-q", "--bare", "-b", "main", str(self.origin))
        self.git(home, "clone", "-q", self.origin.as_uri(), "other")
        self.other = home / "other"
        self.git(self.other, "checkout", "-q", "-B", "main")
        (self.other / "app").mkdir()
        (self.other / "app" / "__main__.py").write_text(FEED)
        self.write(self.other, "state/state.json", {"editions": ["12-21", "12-22"]})
        if feed:
            self.feed(self.other)
        self.push("before")
        # The workflow's checkout knows the last commit only.
        self.git(home, "clone", "-q", "--depth=1", self.origin.as_uri(), "run")
        self.run = home / "run"

    def git(self, where: Path, *args: str) -> str:
        return subprocess.run(["git", *args], cwd=where, env=self.env, check=True, capture_output=True, text=True, timeout=60).stdout

    def feed(self, where: Path) -> None:
        subprocess.run([str(self.home / "bin" / "python"), "-m", "app", "feed"], cwd=where, env=self.env, check=True, timeout=60)

    def write(self, where: Path, path: str, data: object) -> None:
        file = where / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(json.dumps(data))

    def push(self, message: str) -> None:
        self.git(self.other, "add", "-A")
        self.git(self.other, "commit", "-q", "-m", message)
        self.git(self.other, "push", "-q", "origin", "HEAD:main")

    def deliver(self) -> None:
        """The morning's edition is sent, and the feed step has run."""
        self.write(self.run, "state/state.json", {"editions": ["12-21", "12-22", "12-23"]})
        (self.run / "state" / "state.private.enc").write_text("sealed for the 23rd")
        self.feed(self.run)

    def save(self) -> tuple[int, str]:
        done = subprocess.run(["bash", str(SCRIPT)], cwd=self.run, env=self.env, capture_output=True, text=True, timeout=120)
        said = (self.home / "output").read_text() if (self.home / "output").exists() else ""
        assert ("pushed=true" in said) == ("State saved." in done.stdout)
        return done.returncode, done.stdout

    def online(self, path: str) -> object:
        return json.loads(self.git(self.origin, "show", f"main:{path}"))

    def commits(self) -> int:
        return int(self.git(self.origin, "rev-list", "--count", "main"))


@pytest.fixture
def desk(tmp_path):
    return lambda feed=True: Desk(tmp_path, feed)


def test_the_state_and_the_feed_go_out_in_one_commit(desk):
    d = desk()
    d.deliver()
    assert d.save()[0] == 0 and d.commits() == 2
    assert d.online("state/state.json")["editions"][-1] == "12-23"
    assert [e["key"] for e in d.online("feed/index.json")] == ["12-21", "12-22", "12-23"]
    assert d.git(d.origin, "show", "main:state/state.private.enc") == "sealed for the 23rd"


def test_nothing_new_is_no_commit(desk):
    d = desk()
    code, said = d.save()
    assert code == 0 and "State unchanged." in said and d.commits() == 1


@pytest.mark.parametrize("feed", [True, False], ids=["a corrected edition", "a merge that brings the feed"])
def test_what_was_pushed_meanwhile_stays_and_the_state_is_saved(desk, feed):
    d = desk(feed)
    d.deliver()
    d.feed(d.other)
    d.write(d.other, "feed/editions/12-22.json", {"key": "12-22", "rev": 2})
    d.feed(d.other)
    (d.other / "README.md").write_text("new")
    d.push("meanwhile")
    assert d.save()[0] == 0 and d.commits() == 3
    assert d.online("state/state.json")["editions"][-1] == "12-23"
    assert d.online("feed/index.json") == [{"key": "12-21"}, {"key": "12-22", "rev": 2}, {"key": "12-23"}]
    assert d.online("feed/editions/12-22.json")["rev"] == 2 and d.git(d.origin, "show", "main:README.md") == "new"
    # What the step after it tells jsDelivr to fetch again.
    assert d.git(d.run, "show", "--name-only", "--format=", "HEAD", "--", "feed").split() == ["feed/editions/12-23.json", "feed/index.json"]


def test_newer_state_is_never_overwritten(desk):
    d = desk()
    d.deliver()
    d.write(d.other, "state/state.json", {"editions": ["by hand"]})
    d.push("state by hand")
    code, said = d.save()
    assert code == 1 and "Not overwriting newer state" in said and d.commits() == 2
    assert d.online("state/state.json") == {"editions": ["by hand"]}
    # The workflow's artifact is made from this.
    assert json.loads((d.run / "state" / "state.json").read_text())["editions"][-1] == "12-23"


@pytest.mark.parametrize("line", ["answer-lost", "down"])
def test_a_bad_line_to_github_costs_a_moment(desk, line):
    d = desk()
    d.deliver()
    (d.home / "line").write_text(line)
    assert d.save()[0] == 0 and d.commits() == 2 and d.online("state/state.json")["editions"][-1] == "12-23"
