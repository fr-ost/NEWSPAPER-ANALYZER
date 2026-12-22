"""Stage E: configurable relevance scoring rubric.

The weights are starting heuristics, not validated predictions of exam
questions. The score supports selection; it never replaces evidence checks.
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Callable, Iterable

from .config import SCORE_CRITERIA
from .deduplicator import title_signature
from .util import parse_iso

# Same-event test (ranking, the lost-before rule and model merges; the
# analysis queue adds a title condition): two stories report one event when
# they share SAME_EVENT_SHARED words that are rare across the retained events,
# i.e. found in at most max(RARE_MIN_DF, RARE_SHARE * events) of them. Subject
# words ("bank", "gaza") are too common to count; names, places and figures of
# one event are not. Three, not two: with the exam hook in the signature, two
# rare words matched unrelated stories in a replay of the November editions
# ("Exports rise nearly 3%" and "Remittances hit three-month high in November"
# share "billion" and "november"); the real duplicates there shared three or more.
SAME_EVENT_SHARED = 3
RARE_MIN_DF = 3
RARE_SHARE = 0.015
# Skipping an analysis needs stronger evidence, because a skipped story can
# never be sent: this many of the rare words must also be in both titles.
# Exam hooks repeat a storyline's background ("the ICJ ruling that Myanmar
# committed genocide against the Rohingya") and generic verbs ("planning"); in
# a replay of the late-November runs, hook words alone tied the
# Gabtoli-Narayanganj metro line to the Narayanganj-Joydebpur electric train,
# and Myanmar's refusal to comply with the ICJ to Malaysia's migrant returns.
TITLE_SHARED_TO_SKIP = 2
# A topic that reached the weekly cap still takes a story this important.
WEEK_CAP_EXEMPT_PRIORITY = 9
# Thin-day top-up (rank_stories' min_count): the caps it loosens. In a replay
# of the editions of 2026-12-17..20 (one to four stories), the topic cap held
# out a second strong story on a picked topic (Dhaka-Chattogram rail loans
# beside the Shahjalal terminal, UNIFIL's exit beside another UN story) and
# the weekly cap the loss-and-damage fund's first grants, two days running.
# The topic cap had also kept out second reports of one event that the title
# test misses: the selection compares the notes of two stories on one topic
# too (note_signature).
TOPUP_EXTRA_PER_TOPIC = 1
TOPUP_EXTRA_PER_TOPIC_WEEK = 2
# Reserved slots go to the subject's core topics only: bd_ict_digital is a
# science_technology topic, but not the general science the slot is kept for.
RESERVE_TOPIC_PREFIX = {"science_technology": "sci_"}


class ScoreError(ValueError):
    pass


def validate_criteria(raw: object) -> dict[str, float]:
    """Validate model-provided 0-10 sub-scores. Raises ScoreError if malformed."""
    if not isinstance(raw, dict):
        raise ScoreError("scores must be an object")
    out: dict[str, float] = {}
    for key in SCORE_CRITERIA:
        value = raw.get(key)
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            raise ScoreError(f"score {key} missing or not a number")
        if not 0 <= value <= 10:
            raise ScoreError(f"score {key}={value} outside 0-10")
        out[key] = float(value)
    return out


def weighted_score(criteria: dict[str, float], weights: dict[str, float]) -> float:
    """Weighted total on a 0-100 scale, rounded to one decimal."""
    total = sum(weights[k] * criteria[k] for k in SCORE_CRITERIA)
    return round(total * 10, 1)


def event_signature(title: str, hook: str = "") -> set[str]:
    """Words that identify an event: its title plus the screening exam hook
    (English for every source, so it also links Bengali and English reports)."""
    return title_signature(f"{title} {hook}")


def note_signature(note: dict) -> set[str]:
    """Words of a story's note: headline, what happened and key facts. The
    model writes every note in Bengali, so two reports of one event share the
    event's own words here even when one source is English and the other
    Bengali and their titles share none. Evidence for stories on one syllabus
    topic only: in a replay of December's analyses, three rare shared words
    marked 18 of 20 same-topic pairs that were one event (or one storyline),
    but only about a third of the cross-topic pairs."""
    facts = note.get("key_facts") if isinstance(note.get("key_facts"), list) else []
    parts = [note.get("headline_bn"), note.get("what_happened")] + [f.get("fact") if isinstance(f, dict) else None for f in facts]
    return title_signature(" ".join(p for p in parts if isinstance(p, str)))


class EventMatcher:
    """Same-event test with word rarity measured over ``docs``, the event
    signatures of every retained event."""

    def __init__(self, docs: Iterable[set[str]]):
        docs = list(docs)
        self.df = Counter(t for doc in docs for t in doc)
        # A word in half the events or more is never rare: on a tiny state (a
        # fresh start, the offline sample) the floor of 3 would cover most words.
        self.limit = min(max(RARE_MIN_DF, RARE_SHARE * len(docs)), (len(docs) - 1) / 2)

    def rare_shared(self, a: set[str], b: set[str]) -> set[str]:
        return {t for t in a & b if self.df.get(t, 0) <= self.limit}

    def same(self, a: set[str], b: set[str]) -> bool:
        return len(self.rare_shared(a, b)) >= SAME_EVENT_SHARED

    def same_by_titles(self, a: set[str], b: set[str], title_a: set[str], title_b: set[str]) -> bool:
        """``same``, with at least TITLE_SHARED_TO_SKIP of the rare words in
        both titles (``title_a``/``title_b`` are the title signatures)."""
        rare = self.rare_shared(a, b)
        return len(rare) >= SAME_EVENT_SHARED and len(rare & title_a & title_b) >= TITLE_SHARED_TO_SKIP


def can_fill_reserve(topic: str, subject: str | None, reserve_subjects: Iterable[str]) -> bool:
    """A story on syllabus ``topic`` (of ``subject``) can take a reserved slot."""
    return subject in reserve_subjects and topic.startswith(RESERVE_TOPIC_PREFIX.get(subject, ""))


def _subject(story: dict) -> str | None:
    cats = (story.get("analysis") or {}).get("categories") or []
    return cats[0] if cats else None  # the syllabus topic's subject comes first


def _topic(story: dict) -> str | None:
    return (story.get("analysis") or {}).get("syllabus_topic")


def _rank_key(story: dict) -> tuple:
    # Ties go to the higher screening priority, then to the newer report.
    published = parse_iso(story.get("published_at"))
    return (-story["score"], -story.get("priority", 0), -(published.timestamp() if published else 0), story["event_id"])


def _fills_reserve(story: dict, subject: str) -> bool:
    return can_fill_reserve(_topic(story) or "", _subject(story), (subject,))


def rank_stories(
    stories: list[dict],
    min_score: float,
    max_stories: int,
    max_per_topic: int | None = None,
    max_per_subject: int | None = None,
    reserve_subjects: tuple[str, ...] = (),
    *,
    min_priority_normal: float = 0,
    same_event: Callable[[dict, dict], bool] | None = None,
    week_counts: dict[str, int] | None = None,
    max_per_topic_week: int = 0,
    min_count: int = 0,
    topup_min_priority: float | None = None,
) -> list[dict]:
    """Pick the best stories. Never pads: only those meeting ``min_score``.

    ``max_per_topic`` keeps the edition diverse: once a syllabus topic has
    that many stories, lower-scoring stories on the same topic are skipped.
    ``max_per_subject`` does the same per subject (economy, international
    affairs, ...). For each subject in ``reserve_subjects`` that would
    otherwise be missing, its best eligible story takes a slot (the
    lowest-scoring pick of a subject that has more than one story makes way).

    A story needs screening ``priority`` >= ``min_priority_normal`` for a
    normal slot; a weaker one can only come in as a reserved subject's story.
    ``same_event(a, b)`` keeps a second report of a picked event out.
    ``week_counts`` are stories per topic already sent in the last 7 days
    (today and the 6 days before): a topic that has ``max_per_topic_week``
    with them and this edition's picks gets no more unless the story's
    priority is at least WEEK_CAP_EXEMPT_PRIORITY.

    Thin day: with fewer than ``min_count`` picks, stories of priority >=
    ``topup_min_priority`` that meet ``min_score`` fill the edition up to
    ``min_count``, best first, with TOPUP_EXTRA_PER_TOPIC more per topic and
    TOPUP_EXTRA_PER_TOPIC_WEEK more in the weekly cap (same event and the
    subject cap as before). They are marked ``topup``.
    """
    eligible = [s for s in stories if s.get("score", 0) >= min_score]
    eligible.sort(key=_rank_key)
    picked: list[dict] = []
    per_topic: dict[str, int] = {}
    per_subject: dict[str, int] = {}
    week = week_counts or {}

    def fits(story: dict, extra_topic: int = 0, extra_week: int = 0) -> bool:
        topic, subject = _topic(story), _subject(story)
        if max_per_topic and topic and per_topic.get(topic, 0) >= max_per_topic + extra_topic:
            return False
        if max_per_subject and subject and per_subject.get(subject, 0) >= max_per_subject:
            return False
        if (
            max_per_topic_week and topic and week.get(topic, 0) + per_topic.get(topic, 0) >= max_per_topic_week + extra_week
            and story.get("priority", 0) < WEEK_CAP_EXEMPT_PRIORITY
        ):
            return False
        return not (same_event and any(same_event(story, p) for p in picked))

    def take(story: dict) -> None:
        topic, subject = _topic(story), _subject(story)
        picked.append(story)
        if topic:
            per_topic[topic] = per_topic.get(topic, 0) + 1
        if subject:
            per_subject[subject] = per_subject.get(subject, 0) + 1

    for story in eligible:
        if len(picked) >= max_stories:
            break
        if story.get("priority", 0) >= min_priority_normal and fits(story):
            take(story)

    for reserved in reserve_subjects:
        if any(_fills_reserve(s, reserved) for s in picked):
            continue
        candidate = next((s for s in eligible if s not in picked and _fills_reserve(s, reserved) and fits(s)), None)
        if candidate is None:
            continue
        if len(picked) >= max_stories:
            removable = [s for s in picked if per_subject.get(_subject(s), 0) > 1 and _subject(s) not in reserve_subjects]
            if not removable:
                continue
            out = min(removable, key=lambda s: (s["score"], s["event_id"]))
            picked.remove(out)
            o_topic, o_subject = _topic(out), _subject(out)
            if o_topic:
                per_topic[o_topic] -= 1
            if o_subject:
                per_subject[o_subject] -= 1
        take(candidate)

    target = min(min_count, max_stories)
    if topup_min_priority is not None and len(picked) < target:
        for story in eligible:
            if len(picked) >= target:
                break
            if (
                all(story is not p for p in picked) and story.get("priority", 0) >= topup_min_priority
                and fits(story, TOPUP_EXTRA_PER_TOPIC, TOPUP_EXTRA_PER_TOPIC_WEEK)
            ):
                story["topup"] = True
                take(story)
    picked.sort(key=_rank_key)
    return picked
