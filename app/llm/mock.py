"""Offline providers.

``MockProvider`` produces deterministic, clearly labelled placeholder output
from the request payload so the whole pipeline can run without network or
quota (``--offline`` dry runs). It is not an AI and its text is marked
"[মক]" so it can never be mistaken for real analysis.

``ScriptedProvider`` replays queued responses/exceptions for unit tests.
"""

from __future__ import annotations

import json
import re
import unicodedata
import zlib

from ..util import extract_numbers, normalize_digits
from .base import LLMProvider, LLMRequest

_SENTENCE = re.compile(r"(?<=[.!?।])\s+")
_PERIOD = re.compile(unicodedata.normalize("NFC", "জানুয়ারি|ফেব্রুয়ারি|মার্চ|এপ্রিল|জুন|জুলাই|আগস্ট|সেপ্টেম্বর|অক্টোবর|নভেম্বর|ডিসেম্বর|প্রান্তিক"))
# Letters for digits: mock labels keep numbers out of question text.
_LETTERS = "কখগঘঙচছজঝঞ"
_GK_LABEL = re.compile(rf"\(([{_LETTERS}]{{2}})\)")


def _gk_label(headline: str) -> str:
    """Two letters standing for a story's own mock GK year, so stories (and
    days) get different GK items, as real ones are."""
    n = zlib.crc32(headline.encode("utf-8")) % 50
    return _LETTERS[n // 10] + _LETTERS[n % 10]


def _gk_year(text: str) -> int:
    """The mock GK year a question's label stands for (1972 without one)."""
    m = _GK_LABEL.search(text or "")
    if not m:
        return 1972
    return 1950 + 10 * _LETTERS.index(m.group(1)[0]) + _LETTERS.index(m.group(1)[1])


_TOPIC_KEYWORDS = (
    ("remittance", "bd_macro_data"), ("রেমিট্যান্স", "bd_macro_data"),
    ("labour", "bd_parliament_law"), ("শ্রম", "bd_parliament_law"),
    ("cyclone", "env_disaster"), ("ঘূর্ণিঝড়", "env_disaster"),
    ("nepal", "fp_bilateral"), ("নেপাল", "fp_bilateral"),
)
_FALLBACK_TOPICS = ("bd_infrastructure", "int_conflicts", "sci_health", "rep_indices", "env_climate")


def _mock_topic(text: str) -> str:
    """Deterministic syllabus topic for offline runs (keyword, else hash)."""
    low = (text or "").lower()
    for kw, topic in _TOPIC_KEYWORDS:
        if kw in low:
            return topic
    return _FALLBACK_TOPICS[sum(map(ord, low)) % len(_FALLBACK_TOPICS)]


def _sentences(text: str) -> list[str]:
    return [s.strip() for s in _SENTENCE.split(text or "") if len(s.strip()) > 40]


class MockProvider(LLMProvider):
    name = "mock"
    repeats_itself = True

    def generate_raw(self, request: LLMRequest) -> str:
        handler = getattr(self, f"_{request.task}", None)
        if handler is None:
            return json.dumps({"ok": True})
        return json.dumps(handler(request.payload), ensure_ascii=False)

    def _screening(self, payload: dict) -> dict:
        results = []
        for c in payload.get("candidates", []):
            substantial = len(c.get("excerpt", "")) >= 100
            results.append(
                {
                    "id": c["id"],
                    "story_type": "policy_decision" if substantial else "other_low_value",
                    "topic": _mock_topic(c.get("title", "") + " " + c.get("excerpt", "")) if substantial else "none",
                    "exam_hook": "[মক] নমুনা পরীক্ষা-সংযোগ",
                    "decision": "select" if substantial else "reject",
                    "categories": ["bangladesh_affairs"],
                    "rationale": "[মক] দৈর্ঘ্যভিত্তিক নমুনা বাছাই",
                    "exam_focus": "both" if substantial else "none",
                    "priority": 7 if substantial else 2,
                    "same_event_as": [],
                }
            )
        return {"results": results}

    def _analysis(self, payload: dict) -> dict:
        sents = _sentences(payload.get("text", ""))
        with_numbers = [s for s in sents if re.search(r"\d", s)] or sents
        facts = [{"fact": f"[মক] {s}", "evidence": s, "kind": "number", "prelims": True} for s in with_numbers[:3]]
        return {
            "relevant": bool(facts),
            "rejection_reason": "" if facts else "[মক] পর্যাপ্ত তথ্য নেই",
            "headline_bn": f"[মক] {payload.get('headline', '')}",
            "syllabus_topic": _mock_topic(payload.get("headline", "") + " " + payload.get("text", "")[:300]),
            "categories": ["bangladesh_affairs"],
            "exam_focus": "both",
            "likely_question": "[মক] এই খবর থেকে একটি নমুনা প্রশ্ন?",
            "what_happened": f"[মক সারাংশ] {sents[0] if sents else ''}",
            "why_it_matters": "[মক] এটি অফলাইন পরীক্ষার নমুনা লেখা, প্রকৃত বিশ্লেষণ নয়।",
            "key_facts": facts,
            "attributed_claims": [],
            "written_points": ["[মক] লিখিত উত্তরের নমুনা পয়েন্ট এক।", "[মক] লিখিত উত্তরের নমুনা পয়েন্ট দুই।"],
            "background_context": "",
            "institutions": [],
            # Weighted 71.5: just above edition.min_story_score (70), so offline runs still fill an edition.
            "scores": {"syllabus_relevance": 8, "significance": 7, "factual_density": 7, "written_potential": 6, "novelty": 7},
            "evidence_sufficient": bool(facts),
        }

    def _mcq(self, payload: dict) -> dict:
        """Placeholder MCQs that pass the real checks: a GK fact's verified
        question and answer with far-off years as distractors; for a news
        fact, its first small number as an ordinal ('১৯তম')."""
        questions = []
        for fact in payload.get("facts", []):
            if fact.get("question") and fact.get("answer"):
                years = re.findall(r"\d{4}", normalize_digits(fact["answer"]))
                if not years:
                    continue
                year = int(years[0])
                question, correct = fact["question"], fact["answer"]
                distractors = [str(year - 10), str(year + 10), str(year + 20)]
                extra: list[str] = []
            else:
                taken = {int(x) for x in extract_numbers(fact.get("evidence", "")) if x.isdigit()}
                numbers = sorted(x for x in taken if 0 < x < 1000)
                if not numbers:
                    continue
                n = numbers[0]
                free = [m for m in range(n + 1, n + 12) if m not in taken]
                if len(free) < 5:
                    continue
                label = "".join("কখগঘঙচছজঝঞ"[int(d)] for d in fact["fact_id"][1:])  # distinct stems without digits
                # A fact's month goes in the stem with the story's year, as the real rules require.
                period = _PERIOD.search(unicodedata.normalize("NFC", fact.get("fact", "")))
                year = str(fact.get("published", ""))[:4]
                when = f" ({year} সালের {period.group()})" if period and year.isdigit() else ""
                question, correct = f"[মক] নমুনা প্রশ্ন {label}{when}: সঠিক ক্রমিক সংখ্যা কোনটি?", f"{n}তম"
                distractors, extra = [f"{m}তম" for m in free[:3]], [f"{m}তম" for m in free[3:5]]
            idx = len(questions) % 4
            options = distractors[:idx] + [correct] + distractors[idx:]
            questions.append(
                {
                    "question": question,
                    "options": options,
                    "answer_index": idx,
                    "extra_distractors": extra,
                    "explanation": fact.get("fact", ""),
                    "subject": fact.get("subject") or "bangladesh_affairs",
                    "fact_id": fact["fact_id"],
                }
            )
            if len(questions) >= payload.get("count", 3):
                break
        return {"questions": questions}

    def _mcq_check(self, payload: dict) -> dict:
        """Marks the one option whose numbers all appear in the item's fact
        (for GK, the mock year its question's label stands for)."""
        answers = []
        for item in payload.get("items", []):
            known = extract_numbers(item["fact"]) if "fact" in item else {str(_gk_year(item.get("question", "")))}
            hits = [i for i, o in enumerate(item.get("options", [])) if extract_numbers(o) <= known]
            options = item.get("options", [])
            answers.append({"id": item["id"], "answer_index": hits[0] if hits else 0,
                            "answer": options[hits[0] if hits else 0] if options else "", "defensible": hits,
                            "supported": bool(hits), "sure": len(hits) == 1})
        return {"answers": answers}

    def _static_gk(self, payload: dict) -> dict:
        items = []
        for st in payload.get("stories", []):
            label = _gk_label(st.get("headline") or st["id"])
            year = str(_gk_year(f"({label})"))
            bn_year = year.translate(str.maketrans("0123456789", "০১২৩৪৫৬৭৮৯"))
            items.append({
                "story": st["id"],
                "statement": f"[মক] নমুনা সাধারণ জ্ঞান ({label}): প্রতিষ্ঠার সাল {bn_year}।",
                "question": f"[মক] নমুনা প্রশ্ন ({label}): প্রতিষ্ঠার সাল কোনটি?",
                "answer": bn_year,
                "answer_en": year,
                "kind": "year",
            })
        return {"items": items}

    def _static_gk_check(self, payload: dict) -> dict:
        return {"answers": [{"id": q["id"], "answer_en": str(_gk_year(q.get("question", ""))), "sure": True, "static": True,
                             "alternatives": []} for q in payload.get("questions", [])]}

    def _static_gk_audit(self, payload: dict) -> dict:
        return {"items": [{"id": a["id"], "verdict": "true", "static": True, "contested": False, "contradicts_story": False,
                           "restates_story": False} for a in payload.get("statements", [])]}


class ScriptedProvider(LLMProvider):
    """Returns queued responses in order. Items may be str, dict/list or Exception."""

    name = "scripted"

    def __init__(self, responses: list | None = None):
        self.responses = list(responses or [])
        self.requests: list[LLMRequest] = []

    def queue(self, *items) -> None:
        self.responses.extend(items)

    def generate_raw(self, request: LLMRequest) -> str:
        self.requests.append(request)
        if not self.responses:
            raise AssertionError(f"ScriptedProvider has no response queued for task {request.task}")
        item = self.responses.pop(0)
        if callable(item) and not isinstance(item, (str, dict, list)):
            item = item(request)
        if isinstance(item, Exception):
            raise item
        if isinstance(item, (dict, list)):
            return json.dumps(item, ensure_ascii=False)
        return item
