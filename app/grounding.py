"""Deterministic checks that model output is supported by the source text.

These checks are deliberately strict. A fact or sentence that cannot be
tied to the retrieved text is dropped rather than shown: a missing fact is
better than an invented one.
"""

from __future__ import annotations

import re
import unicodedata

from .util import extract_numbers, fold_number_words, halves_to_digits, normalize_digits, normalize_text, stated_numbers, tokens, words_to_digits

_URL = re.compile(r"(https?://\S+|www\.\S+|\b[\w-]+\.(?:com|net|org|bd|io|xyz|info)/\S*)", re.I)
_SENTENCE_SPLIT = re.compile(r"(?<=[.!?।])\s+")
_QUOTES = str.maketrans({c: " " for c in "\"'“”‘’«»„`"})
_CONTROL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")

# A four-digit year standing alone (not part of a longer number such as 12,026).
_YEAR = re.compile(r"(?<![\d.,])(\d{4})(?![\d]|[.,]\d)")

EVIDENCE_TOKEN_COVERAGE = 0.85
MIN_EVIDENCE_TOKENS = 3


def clean_model_text(value: object, limit: int = 800) -> str:
    """Coerce to a single safe plain-text string: no URLs, no control chars."""
    if not isinstance(value, str):
        return ""
    text = _CONTROL.sub(" ", value)
    text = _URL.sub("", text)
    text = re.sub(r"[ \t]+", " ", text).strip()
    if len(text) > limit:
        text = text[:limit].rsplit(" ", 1)[0] + "…"
    return text


# A word that came out half Bengali, half English, as models now and then write
# one: "বাজেটary ব্যয়" (edition of 12-08), "ভুulnerable" (12-22), "probeটি"
# (11-23). Not a name or an abbreviation with its ending ("IMF-এর",
# "iPhoneএর", "COP31এ") and not a figure with its unit.
_BN_LETTER = "\u0981-\u09E3"
_MIXED_WORD = re.compile(rf"[{_BN_LETTER}][a-z]|(?<![A-Za-z])[a-z]{{2,}}[{_BN_LETTER}]")


# English left standing in a Bengali sentence: "lean season-এ", "terabits per
# second" (edition of 12-11). Words without any capital: names, titles and
# abbreviations have one ("Board of Peace", "iPhone"). In brackets a term may
# follow its Bengali word, and a web address has dots.
_IN_BRACKETS = re.compile(r"\([^()]*\)|\[[^\[\]]*\]")
_LATIN_RUN = re.compile(r"[A-Za-z][A-Za-z.'’&/-]*(?:[ \u00A0]+[A-Za-z][A-Za-z.'’&/-]*)*")


def mixed_words(text: str) -> int:
    """How many words of ``text`` mix Bengali and English letters."""
    return len(_MIXED_WORD.findall(text or ""))


def foreign_words(text: str) -> list[str]:
    """The words and phrases of a Bengali ``text`` that are in English, or half
    in English, and should not be."""
    found, rest = [], []
    for word in (text or "").split():
        (found if _MIXED_WORD.search(word) else rest).append(word)
    for m in _LATIN_RUN.finditer(_IN_BRACKETS.sub(" ", " ".join(rest))):
        run = m.group().strip(" \u00A0.'’&/-")
        if run == run.lower() and "." not in run and sum(c.isalpha() for c in run) >= 3:
            found.append(run)
    return found


def _norm_for_match(text: str) -> str:
    return normalize_text(text.translate(_QUOTES))


def evidence_supported(evidence: str, source_text: str) -> bool:
    """True if the quoted evidence appears in the source (allowing tiny drift)."""
    if not evidence or not source_text:
        return False
    ev = _norm_for_match(evidence)
    src = _norm_for_match(source_text)
    if len(ev) < 12:
        return False
    if ev in src:
        return True
    ev_tokens = tokens(evidence)
    if len(ev_tokens) < MIN_EVIDENCE_TOKENS:
        return False
    src_tokens = set(tokens(source_text))
    covered = sum(1 for t in ev_tokens if t in src_tokens)
    return covered / len(ev_tokens) >= EVIDENCE_TOKEN_COVERAGE


def numbers_supported(text: str, allowed: set[str]) -> bool:
    """Every number of the text is among those allowed; a half counts in any
    form ("সাড়ে ৭ হাজার" where the source has 7,500)."""
    return any(extract_numbers(t) <= allowed for t in (text, halves_to_digits(text), halves_to_digits(text, decimal=True)))


# Openings that point back to the sentence before. Once that one is cut they
# refer to nothing, or to the wrong thing: "এতে ৪.৫৯ কোটি সক্রিয় সংযোগ ..." opened
# a summary (edition of 12-08), "এ নিয়ে চলতি বছরে ..." another (12-22).
_LEANS_BACK = re.compile(unicodedata.normalize(
    "NFC",
    r"^(?:এতে|এ নিয়ে|এ ছাড়া|এছাড়া|এ সময়|এর|এসব|এগুলো|এটি|এটা|এই|এমন|ওই|সেই|সেটি|একই|সেখানে|এখানে|তিনি|তারা|তাঁরা|তাদের|তাঁদের"
    r"|তার|তাঁর|তবে|কিন্তু|ফলে|আর|এবং|অন্যদিকে|পাশাপাশি|এরপর|পরে)(?=[\s,])",
))


def filter_unsupported_sentences(
    text: str, allowed_numbers: set[str], banned: re.Pattern | None = None, years_for=None, whole: bool = False,
) -> tuple[str, int]:
    """Drop sentences that contain numbers not present in the allowed set (or
    that match ``banned``, e.g. meta text about the syllabus or the article).
    ``years_for(sentence)`` adds the years that sentence may state unquoted.
    With ``whole``, a sentence that leans on a dropped one goes with it."""
    if not text:
        return "", 0
    kept, dropped, gap = [], 0, False
    for sentence in _SENTENCE_SPLIT.split(text):
        if not sentence.strip():
            continue
        allowed = allowed_numbers | years_for(sentence) if years_for else allowed_numbers
        fits = numbers_supported(sentence, allowed) and not (banned and banned.search(sentence))
        if fits and not (whole and gap and _LEANS_BACK.match(unicodedata.normalize("NFC", sentence.strip()))):
            kept.append(sentence.strip())
            gap = False
        else:
            dropped += 1
            gap = True
    return " ".join(kept), dropped


def verify_fact(fact: str, evidence: str, source_text: str, years: frozenset[str] | set[str] = frozenset()) -> bool:
    """A fact is verified when its evidence quote is in the source and every
    number in the fact also appears in that evidence quote, in digits or in
    words ("a seven-member committee" for "৭ সদস্যের কমিটি").

    ``years`` (see ``analysis.implied_years``: the publication year, or the
    year of the publication month or the month before) may appear in the fact
    without being in the quote, so "২০২৬ সালের নভেম্বরে রপ্তানি ৪ বিলিয়ন
    ডলার" in a December 2026 story verifies against "...rose to $4 billion":
    naming the year makes the fact stand alone. Only the year itself is
    exempt; a fiscal-year suffix ("২০২৬-২৭") must still be in the quote.
    "২৭ শতাংশ" doesn't pass for the quote's "সাড়ে ২৭ শতাংশ"."""
    if not fact or not evidence_supported(evidence, source_text):
        return False
    probe = fact
    if years:
        probe = _YEAR.sub(lambda m: " " if m.group(1) in years else m.group(0), normalize_digits(fact))
    worded = words_to_digits(evidence)
    without_half = extract_numbers(worded) - extract_numbers(halves_to_digits(worded))
    return numbers_supported(probe, stated_numbers(evidence)) and not extract_numbers(halves_to_digits(probe)) & without_half


CLOSE_WORDS = 8
_BN_WORD = re.compile(r"[\u0980-\u09FF]+")  # in tokens(), which has the digits in ASCII


def close_to_quote(fact: str, evidence: str, names: list[str] | tuple = ()) -> bool:
    """The fact is nearly the paper's own sentence: CLOSE_WORDS or more
    Bengali words in a row are the quote's. Figures, the words of ``names``
    and English titles have to stay as they are: they neither count nor end
    the row."""
    fixed = {word for name in names for word in tokens(name)}
    quote = tokens(fold_number_words(evidence))
    row = [0] * (len(quote) + 1)  # row[i]: the words in common that end at quote[i - 1]
    for word in tokens(fold_number_words(fact)):
        counts = word not in fixed and bool(_BN_WORD.fullmatch(word))
        row = [0] + [row[i] + counts if other == word else 0 for i, other in enumerate(quote)]
        if max(row) >= CLOSE_WORDS:
            return True
    return False
