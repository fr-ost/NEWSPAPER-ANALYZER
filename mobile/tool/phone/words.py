"""The app's own words (lib/core/strings.dart), so that the tour doesn't break
when one of them is changed."""

from __future__ import annotations

import re
from pathlib import Path

_FILE = Path(__file__).resolve().parents[2] / "lib" / "core" / "strings.dart"
_CONST = re.compile(r"static const (\w+) =\s*'((?:[^'\\]|\\.)*)'", re.S)


def words() -> dict[str, str]:
    out = {name: _plain(text) for name, text in _CONST.findall(_FILE.read_text(encoding="utf-8"))}
    if len(out) < 100:
        raise SystemExit(f"{_FILE.name} can't be read: only {len(out)} words found")
    return out


def _plain(text: str) -> str:
    """A Dart string as it reads: with its quotes and its characters written as numbers."""
    return re.sub(r"\\u([0-9A-Fa-f]{4})", lambda m: chr(int(m[1], 16)), text.replace("\\'", "'"))


def bn(n: object) -> str:
    return str(n).translate(str.maketrans("0123456789", "০১২৩৪৫৬৭৮৯"))
