"""Regression tests from the audit of the static GK and the quizzes sent in
November-December 2026 (140 GK items, 46 quizzes): the rules, the read-time
re-check of stored GK, the 30-day quiz memory and graceful degradation of the
extra check calls."""

import hashlib
import json
import re
import shutil
from dataclasses import replace
from datetime import date, timedelta
from pathlib import Path

import pytest

from app.config import ConfigError, load_settings
from app.enrichment import enrich_static_gk, gk_problem, static_problem, validate_gk
from app.llm import (
    CallsKeptError, FallbackClient, InvalidResponseError, LLMRequest, QuotaExhaustedError, TransientLLMError, build_client, calls_fit,
)
from app.llm.mock import MockProvider, ScriptedProvider
from app.pipeline import Pipeline
from app.questions import (
    McqOutcome,
    _extra_distractors,
    _is_figure,
    _units,
    arrange_options,
    as_quiz_poll,
    asked_before,
    build_fact_pool,
    check_mcqs,
    explanation_with_source,
    fact_key,
    generate_mcqs_from_pool,
    option_problem,
    quizzable,
    recent_mcqs,
    record_mcqs,
    stem_problem,
    validate_mcqs,
    verify_mcqs,
)
from app.render import render_pdf_html
from app.revision import checked_gk, digest_story, render_monthly_pdf_html, render_weekly, sent_gk, weekly_fact_pool
from app.util import normalize_digits

from .conftest import NOW, FakeTelegram, no_sleep
from .test_openai_fallback import client, named

TODAY = date(2026, 12, 3)
SENT = json.loads((Path(__file__).parent / "fixtures" / "gk_sent_2026-11-28_to_12-03.json").read_text(encoding="utf-8"))
AUDIT_OK = {"verdict": "true", "static": True, "contested": False, "contradicts_story": False, "restates_story": False}


def story(eid="e1", headline="জাতিসংঘে আলোচনা", facts=(), gk=None):
    note = {"headline_bn": headline, "what_happened": "", "categories": ["international_affairs"],
            "key_facts": [{"fact": f, "evidence": f, "prelims": True} for f in facts]}
    if gk is not None:
        note["static_gk"] = gk
    return {"event_id": eid, "primary_url": f"https://example.com/{eid}", "primary_source": "X", "analysis": note}


# ------------------------------------------------------------------ static GK rules

BAD_GK = [  # the audit's wrong, not-static and garbled items: (statement, question, answer_en)
    ("বাংলাদেশ ২০২৬ সালের নভেম্বরে স্বল্পোন্নত দেশ থেকে উত্তরণের কথা রয়েছে।", "বাংলাদেশের এলডিসি উত্তরণের নির্ধারিত সময় কী?", "November 2026"),
    ("রোহিঙ্গা সংকটের সূচনা ২০১৭ সালের সহিংসতা ও বাস্তুচ্যুতির পর্বের সঙ্গে যুক্ত।", "রোহিঙ্গা সংকট কোন সালের সহিংসতা ও বাস্তুচ্যুতির পর্বের সঙ্গে যুক্ত?", "2017"),
    ("বাংলাদেশ-ভারত আন্তর্জাতিক সীমান্তের দৈর্ঘ্য প্রায় ৪,০৯৬ কিলোমিটার।", "বাংলাদেশ-ভারত আন্তর্জাতিক সীমান্তের দৈর্ঘ্য প্রায় কত কিলোমিটার?", "4096 km"),
    ("ভলোদিমির জেলেনস্কি ইউক্রেনের প্রেসিডেন্ট।", "ভলোদিমির জেলেনস্কি কোন দেশের প্রেসিডেন্ট?", "Ukraine"),
    ("ভলকার টুর্ক জাতিসংঘের মানবাধিকারবিষয়ক হাইকমিশনার।", "ভলকার টুর্ক কোন পদে আছেন?", "UN High Commissioner for Human Rights"),
    ("বাংলাদেশের মানব উন্নয়ন সূচকের শ্রেণি মাঝারি মানব উন্নয়ন।", "বাংলাদেশ কোন মানব উন্নয়ন শ্রেণিতে আছে?", "Medium human development"),
    ("গাজার শান্তি পরিকল্পনা জাতিসংঘ নিরাপত্তা পরিষদের অনুমোদন পেয়েছিল।", "গাজার শান্তি পরিকল্পনাটি কোন জাতিসংঘ অঙ্গের অনুমোদন পেয়েছিল?", "UN Security Council"),
    ("রোহিঙ্গাদের বিষয়ে জাতিসংঘ সাধারণ পরিষদ ১৯৪৫ সালে গঠিত হয়।", "জাতিসংঘ সাধারণ পরিষদ কোন সালে গঠিত হয়?", "1945"),
    ("আন্তর্জাতিক আদালতের প্রধান বিচারিক সংস্থা হলো আন্তর্জাতিক বিচার আদালত।", "জাতিসংঘের প্রধান বিচারিক অঙ্গ কী?", "International Court of Justice"),
    ("বাংলাদেশে শিল্পঋণের সর্বোচ্চ সীমা নির্ধারণের দায়িত্ব নীতিগতভাবে বাংলাদেশ ব্যাংকের।", "বাংলাদেশে ব্যাংক খাতের নিয়ন্ত্রণকারী প্রধান সংস্থা কোনটি?", "Bangladesh Bank"),
]

GOOD_GK = [  # correct textbook items the rules must keep: (statement, question, answer, answer_en)
    ("জাতিসংঘ নিরাপত্তা পরিষদে ১৫টি সদস্যরাষ্ট্র থাকে।", "জাতিসংঘ নিরাপত্তা পরিষদে কতটি সদস্যরাষ্ট্র থাকে?", "১৫", "15"),
    ("বাংলাদেশের সংবিধানের ২২ অনুচ্ছেদে বিচার বিভাগের পৃথক্‌করণের নীতি আছে।", "বাংলাদেশের সংবিধানের কোন অনুচ্ছেদে বিচার বিভাগের পৃথক্‌করণের নীতি আছে?", "২২ অনুচ্ছেদ", "Article 22"),
    ("বাংলাদেশে দায়রা আদালত ও ম্যাজিস্ট্রেট আদালতের কার্যক্রমে ফৌজদারি কার্যবিধি ১৮৯৮ প্রযোজ্য।",
     "বাংলাদেশে দায়রা আদালত ও ম্যাজিস্ট্রেট আদালতের কার্যক্রমে কোন ফৌজদারি কার্যবিধি প্রযোজ্য?", "১৮৯৮ সালের ফৌজদারি কার্যবিধি", "Code of Criminal Procedure, 1898"),
    ("কিয়োটো প্রোটোকল ১৯৯৭ সালে গৃহীত হয়।", "কিয়োটো প্রোটোকল কোন সালে গৃহীত হয়?", "১৯৯৭", "1997"),
    ("ন্যাটোর সদর দপ্তর বেলজিয়ামের ব্রাসেলসে অবস্থিত।", "ন্যাটোর সদর দপ্তর কোথায় অবস্থিত?", "ব্রাসেলস", "Brussels"),
    ("আন্তর্জাতিক বিচার আদালতের সদর দপ্তর নেদারল্যান্ডসের দ্য হেগে অবস্থিত।", "আন্তর্জাতিক বিচার আদালতের সদর দপ্তর কোথায়?", "দ্য হেগ", "The Hague"),
    ("জলবায়ু পরিবর্তনবিষয়ক জাতিসংঘ ফ্রেমওয়ার্ক কনভেনশন ১৯৯২ সালে গৃহীত হয়।", "UNFCCC কোন সালে গৃহীত হয়?", "১৯৯২", "1992"),
    ("প্রথম কনফারেন্স অব দ্য পার্টিজ ১৯৯৫ সালে বার্লিনে অনুষ্ঠিত হয়।", "প্রথম COP কোন সালে এবং কোথায় অনুষ্ঠিত হয়?", "১৯৯৫ সালে বার্লিনে", "1995, Berlin"),
    ("গণহত্যা প্রতিরোধ ও শাস্তির আন্তর্জাতিক সনদ ১৯৪৮ সালে গৃহীত হয়।", "গণহত্যা প্রতিরোধ ও শাস্তির আন্তর্জাতিক সনদ কোন সালে গৃহীত হয়?", "১৯৪৮ সাল", "1948"),
    ("বাল্যবিবাহ নিরোধ আইন ২০১৭ বাংলাদেশে কার্যকর হয়েছে।", "বাংলাদেশের বাল্যবিবাহ নিরোধ আইনের বছর কত?", "২০১৭", "2017"),
]


@pytest.mark.parametrize("statement, question, answer_en", BAD_GK)
def test_audited_wrong_or_non_static_gk_is_rejected(statement, question, answer_en):
    assert gk_problem(statement, TODAY, question, answer_en)
    item = {"story": "s1", "statement": statement, "question": question, "answer": answer_en, "answer_en": answer_en, "kind": "other"}
    kept, _ = validate_gk({"items": [item]}, {"s1": story()}, TODAY)
    assert kept == []


@pytest.mark.parametrize("statement, question, answer, answer_en", GOOD_GK)
def test_audited_correct_gk_is_kept(statement, question, answer, answer_en):
    assert gk_problem(statement, TODAY, question, answer_en) is None
    item = {"story": "s1", "statement": statement, "question": question, "answer": answer, "answer_en": answer_en, "kind": "other"}
    kept, reasons = validate_gk({"items": [item]}, {"s1": story()}, TODAY)
    assert len(kept) == 1, reasons


@pytest.mark.parametrize("praay", ["প্রায়", "প্রায়"])  # য় as one code point or two
def test_hedge_matches_both_spellings_of_praay(praay):
    assert static_problem(f"পদ্মা সেতুর দৈর্ঘ্য {praay} ছয় কিলোমিটার।") == "hedged statement"


def test_a_gk_item_sent_in_the_last_30_days_is_not_proposed_again():
    recent = [("1949", "ন্যাটো কোন সালে গঠিত হয়?")]
    assert static_problem("ন্যাটো ১৯৪৯ সালে গঠিত হয়।", "ন্যাটো কত সালে গঠিত হয়?", "1949", TODAY, recent) == "repeat of an item sent in the last 30 days"
    assert static_problem("জেনেভা কনভেনশন ১৯৪৯ সালে গৃহীত হয়।", "জেনেভা কনভেনশন কোন সালে গৃহীত হয়?", "1949", TODAY, recent) is None


def gk_fact(question, answer_en, story_h="x", answer=""):
    return {"basis": "gk", "story": story_h, "fact": "", "gk_question": question, "gk_answers": [answer, answer_en]}


RECENT = [("1945", "জাতিসংঘ কোন সালে প্রতিষ্ঠিত হয়?"), ("Geneva", "বিশ্ব স্বাস্থ্য সংস্থার সদর দপ্তর কোথায়?"),
          ("Washington, D.C.", "বিশ্বব্যাংক গ্রুপের সদর দপ্তর কোথায়?")]


@pytest.mark.parametrize("statement, question, answer_en, repeat", [
    # The same fact reworded, or its answer written another way, is a repeat.
    ("জাতিসংঘ ১৯৪৫ সালে প্রতিষ্ঠা লাভ করে।", "জাতিসংঘ কত সালে প্রতিষ্ঠা লাভ করে?", "1945", True),
    ("বিশ্বব্যাংক গ্রুপের সদর দপ্তর যুক্তরাষ্ট্রের ওয়াশিংটন, ডি.সি.-তে।", "বিশ্বব্যাংক গ্রুপের সদর দপ্তর কোথায়?", "Washington, D.C.", True),
    ("বিশ্বব্যাংক গ্রুপের সদর দপ্তর ওয়াশিংটন ডিসিতে অবস্থিত।", "বিশ্বব্যাংক গ্রুপের সদর দপ্তর কোথায় অবস্থিত?", "Washington DC", True),
    ("বিশ্ব স্বাস্থ্য সংস্থার সদর দপ্তর জেনেভায়।", "বিশ্ব স্বাস্থ্য সংস্থার সদর দপ্তর কোথায় অবস্থিত?", "Geneva", True),
    # Another body with the same answer is not: the template ('কোন সালে প্রতিষ্ঠিত', 'সদর দপ্তর') doesn't count.
    ("ইউনেস্কো ১৯৪৫ সালে প্রতিষ্ঠিত হয়।", "ইউনেস্কো কোন সালে প্রতিষ্ঠিত হয়?", "1945", False),
    ("আইএমএফ ১৯৪৫ সালে প্রতিষ্ঠিত হয়।", "আইএমএফ কোন সালে প্রতিষ্ঠিত হয়?", "1945", False),
    ("জাতিসংঘ সাধারণ পরিষদ ১৯৪৫ সালে গঠিত হয়।", "জাতিসংঘ সাধারণ পরিষদ কোন সালে গঠিত হয়?", "1945", False),
    ("বিশ্ব বাণিজ্য সংস্থার সদর দপ্তর জেনেভায় অবস্থিত।", "বিশ্ব বাণিজ্য সংস্থার সদর দপ্তর কোথায়?", "Geneva", False),
    ("আন্তর্জাতিক শ্রম সংস্থার সদর দপ্তর জেনেভায় অবস্থিত।", "আন্তর্জাতিক শ্রম সংস্থার সদর দপ্তর কোথায়?", "Geneva", False),
    ("আন্তর্জাতিক মুদ্রা তহবিলের সদর দপ্তর ওয়াশিংটন, ডি.সি.-তে।", "আন্তর্জাতিক মুদ্রা তহবিলের সদর দপ্তর কোথায়?", "Washington, D.C.", False),
])
def test_the_repeat_rule_and_the_quiz_memory_tell_facts_with_one_answer_apart(statement, question, answer_en, repeat):
    assert static_problem(statement, question, answer_en, TODAY, RECENT) == ("repeat of an item sent in the last 30 days" if repeat else None)
    history = [{"date": "2026-12-01", **fact_key(gk_fact(rq, a))} for a, rq in RECENT]
    assert asked_before(gk_fact(question, answer_en), history) is repeat


@pytest.mark.parametrize("statement, problem", [
    ("বাংলাদেশ পরিকল্পনা কমিশন ১৯৭২ সালে গঠিত হয়।", None),
    ("বাংলাদেশের প্রথম পঞ্চবার্ষিক পরিকল্পনা ১৯৭৩ সালে শুরু হয়।", None),
    ("প্যারিস চুক্তির লক্ষ্য হলো বৈশ্বিক উষ্ণতা ২ ডিগ্রি সেলসিয়াসের অনেক নিচে রাখা।", None),  # stored 11-12
    ("টেকসই উন্নয়ন লক্ষ্যমাত্রা (এসডিজি) ২০১৫ সালে জাতিসংঘে গৃহীত হয়।", None),
    ("গাজার শান্তি পরিকল্পনা জাতিসংঘ নিরাপত্তা পরিষদের অনুমোদন পেয়েছিল।", "plan, schedule or current state"),
    ("ভারতের সংসদীয় আসনে নারীদের জন্য সংরক্ষণের পরিকল্পনা ৩৩ শতাংশ।", "plan, schedule or current state"),
    ("এইডস নির্মূলের বৈশ্বিক লক্ষ্য ২০৩০ সালের মধ্যে জনস্বাস্থ্যের হুমকি হিসেবে একে শেষ করা।", "plan, schedule or current state"),
    ("সরকার রাজস্ব আদায়ের লক্ষ্যমাত্রা নির্ধারণ করেছে।", "plan, schedule or current state"),
    ("সংস্থাটি নতুন লক্ষ্য নির্ধারণ করেছে।", "plan, schedule or current state"),
])
def test_plan_and_goal_words_spare_names_and_a_treatys_goal(statement, problem):
    assert static_problem(statement) == problem


def test_a_full_form_question_is_kept_whatever_its_sentence_says():
    cop = "UNFCCC-এর অধীনে COP হলো Conference of the Parties-এর সংক্ষিপ্ত রূপ।"  # stored 11-16
    assert static_problem(cop, "COP-এর পূর্ণরূপ কী?", "Conference of the Parties") is None
    assert static_problem(cop, "Conference of the Parties-এর সংক্ষিপ্ত রূপ কী?", "COP") == "abbreviation of a name already written out"
    assert static_problem(cop) == "abbreviation of a name already written out"  # a sentence alone can't tell


def test_the_contested_bangladesh_bank_founding_year_is_retracted():
    question = "বাংলাদেশ ব্যাংক কোন সালে প্রতিষ্ঠিত হয়?"
    for statement in ("বাংলাদেশ ব্যাংক ১৯৭২ সালে প্রতিষ্ঠিত হয়।", "বাংলাদেশ ব্যাংক দেশের কেন্দ্রীয় ব্যাংক হিসেবে ১৯৭২ সালে প্রতিষ্ঠিত হয়।"):
        assert gk_problem(statement, TODAY, question, "1972") == gk_problem(statement, TODAY) == "retracted after an audit"
        item = {"story": "s1", "statement": statement, "question": question, "answer": "১৯৭২", "answer_en": "1972", "kind": "year"}
        assert validate_gk({"items": [item]}, {"s1": story()}, TODAY) == ([], ["retracted after an audit"])
    assert gk_problem("বাংলাদেশের সংবিধান ১৯৭২ সালে গৃহীত হয়।", TODAY, "বাংলাদেশের সংবিধান কোন সালে গৃহীত হয়?", "1972") is None
    assert gk_problem("বাংলাদেশ ব্যাংকের সদর দপ্তর মতিঝিলে অবস্থিত।", TODAY) is None


# ------------------------------------------------------------------ read-time check of stored GK


def test_read_time_check_on_the_gk_sent_in_the_audited_week():
    """The 12-04 weekly revision re-sends the GK of 11-28..12-03: everything the
    audit found wrong, not static, garbled, restating the news or contested
    (Bangladesh Bank 1972, retracted) is dropped, nothing it found correct is
    lost, and an old digest without the question gets the same verdicts."""
    today = date(2026, 12, 4)
    dropped = {r["statement"] for r in SENT if gk_problem(r["statement"], today, r["question"], r["answer_en"])}
    flagged = {r["statement"] for r in SENT if r["audit"][0] in "WNR" or "garbled" in r["audit"]}
    contested = {r["statement"] for r in SENT if r["audit"] == "D-contested-date"}
    correct = {r["statement"] for r in SENT if r["audit"] == "C"}
    assert len(flagged) == 7 and flagged <= dropped
    assert len(contested) == 2 and contested <= dropped
    assert correct and not correct & dropped
    kept = {r["statement"] for r in SENT} - dropped
    assert any("ফৌজদারি কার্যবিধি ১৮৯৮" in s for s in kept) and any("২২ অনুচ্ছেদে" in s for s in kept)
    assert dropped == {r["statement"] for r in SENT if gk_problem(r["statement"], today)}
    assert len(SENT) == 60 and sum(r["statement"] in dropped for r in SENT) == 28


def _digests(with_questions=True):
    days: dict[str, list[dict]] = {}
    for r in SENT:
        days.setdefault(r["date"], []).append(r)
    out = []
    for day, rows in sorted(days.items()):
        s = {"h": f"খবর {day}", "topic": "t", "subject": "international_affairs", "f": [], "g": [r["statement"] for r in rows], "u": "", "src": "X"}
        if with_questions:
            s["gq"] = [[r["question"], r["answer"], r["answer_en"]] for r in rows]
        out.append((day, s))
    return out


@pytest.mark.parametrize("with_questions", [True, False])
def test_weekly_monthly_and_pdf_never_resend_dropped_gk(with_questions):
    entries = _digests(with_questions)
    first, last = date(2026, 11, 28), date(2026, 12, 4)
    dropped = [r["statement"] for r in SENT if gk_problem(r["statement"], last, r["question"], r["answer_en"])]
    weekly = "\n".join(render_weekly(entries, first, last, []))
    monthly = render_monthly_pdf_html("2026-11", entries, "", today=last)
    pdf = render_pdf_html(last, [], [], [], [], weekly={"from": first.isoformat(), "to": last.isoformat(), "entries": [list(e) for e in entries], "mcqs": []})
    for text in (weekly, monthly, pdf):
        assert not [s for s in dropped if s in text]
        assert "ফৌজদারি কার্যবিধি ১৮৯৮" in text
        assert "দুইবার যাচাই" not in text  # the label no longer claims a double check by two models
    assert sum(len(checked_gk(s, last)) for _d, s in entries) == 32


def test_weekly_quiz_pool_uses_the_verified_question_and_skips_dropped_gk():
    pool = weekly_fact_pool(_digests(), today=date(2026, 12, 4))
    gk = [f for f in pool if f["basis"] == "gk"]
    assert gk and all(f["gk_question"] and f["gk_answers"][0] for f in gk)
    assert not any("টুর্ক" in f["fact"] or "প্রায়" in f["fact"] for f in gk)
    # The story cap counts per thread: top_entries gives each entry its
    # thread's id; these raw digests (no thread, no event id) are one each.
    assert len({f["event_id"] for f in pool}) == len({f["story"] for f in pool}) > 1
    # A digest saved before questions were kept offers no GK to the quiz without a lookup.
    assert not [f for f in weekly_fact_pool(_digests(with_questions=False), today=date(2026, 12, 4)) if f["basis"] == "gk"]


def test_stored_gk_of_a_reused_story_is_rechecked(make_pipeline):
    good = {"statement": GOOD_GK[4][0], "question": GOOD_GK[4][1], "answer": GOOD_GK[4][2], "answer_en": GOOD_GK[4][3], "kind": "place"}
    bad = {"statement": BAD_GK[4][0], "question": BAD_GK[4][1], "answer": "হাইকমিশনার", "answer_en": BAD_GK[4][2], "kind": "other"}
    pipe = make_pipeline()
    pipe.state = pipe.store.load()
    st = story(gk=[good, bad])
    pipe._enrich([st], TODAY)
    assert st["analysis"]["static_gk"] == [good] and pipe.llm.calls_made == 0


def test_every_gk_item_an_edition_showed_is_remembered():
    """A story shows up to three GK items; the digest keeps them all, and the
    repeat rule's memory reads a third item from the event when an older
    digest kept only two."""
    items = [NATO, {"statement": GOOD_GK[3][0], "question": GOOD_GK[3][1], "answer": "১৯৯৭", "answer_en": "1997", "kind": "year"},
             {"statement": GOOD_GK[8][0], "question": GOOD_GK[8][1], "answer": "১৯৪৮ সাল", "answer_en": "1948", "kind": "year"}]
    digest = digest_story(story(gk=items))
    assert digest["g"] == [g["statement"] for g in items] and len(digest["gq"]) == 3
    old = {**digest, "g": digest["g"][:2], "gq": digest["gq"][:2]}
    unsent = {"statement": GOOD_GK[5][0], "question": GOOD_GK[5][1], "answer": "দ্য হেগ", "answer_en": "The Hague", "kind": "place"}
    state = {"digest": {"2026-12-01": {"date": "2026-12-01", "stories": [old]}},
             "events": {"e1": {"included_in": "2026-12-01", "analysis": {"static_gk": items}},
                        "e2": {"included_in": "2026-10-20", "analysis": {"static_gk": [unsent]}},  # outside the 30 days
                        "e3": {"included_in": None, "analysis": {"static_gk": [unsent]}}}}
    sent = sent_gk(state, date(2026, 11, 3), TODAY)
    assert sent == [(g["statement"], g["question"], g["answer"], g["answer_en"]) for g in items]
    recent = [(a_en, q) for _st, q, _a, a_en in sent]
    assert static_problem(items[2]["statement"], items[2]["question"], "1948", TODAY, recent) == "repeat of an item sent in the last 30 days"


# ------------------------------------------------------------------ quiz rules


def fact(fid, text, basis="article", eid=None, story_h="", year="2026", published="2026-12-03", **kw):
    return {"fact_id": fid, "story": story_h or f"খবর {fid}", "fact": text, "evidence": kw.pop("evidence", text), "basis": basis,
            "subject": "economy", "event_id": eid or f"e{fid}", "url": f"https://example.com/{fid}", "source_name": "X", "year": year,
            "published": published, **kw}


def mcq(fid, question, options, idx, **kw):
    return {"question": question, "options": list(options), "answer_index": idx, "explanation": "", "subject": "economy", "fact_id": fid, **kw}


EXPORTS = fact("f1", "নভেম্বরে বাংলাদেশের পণ্য রপ্তানি বছরওয়ারি প্রায় ৩ শতাংশ বেড়ে ৪ বিলিয়ন ডলারে পৌঁছায়।",
               evidence="Bangladesh’s merchandise exports rose nearly 3 percent year-on-year to $4 billion in November",
               story_h="নভেম্বরে বাংলাদেশের রপ্তানি প্রায় ৩ শতাংশ বেড়েছে")
EXPORT_OPTIONS = ("৩ বিলিয়ন ডলার", "৪ বিলিয়ন ডলার", "৪.৫ বিলিয়ন ডলার", "৫ বিলিয়ন ডলার")


def test_the_wrong_year_quiz_of_12_03_is_rejected():
    sent = mcq("f1", "বাংলাদেশের পণ্য রপ্তানি ২০২৫ সালের নভেম্বর মাসে কত ডলারে পৌঁছায়?", EXPORT_OPTIONS, 1)
    out = validate_mcqs({"questions": [sent]}, [EXPORTS], 3)
    assert out.questions == [] and out.reasons == ["stem states a number or year the fact does not"]
    no_year = mcq("f1", "নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", EXPORT_OPTIONS, 1)
    assert validate_mcqs({"questions": [no_year]}, [EXPORTS], 3).reasons == ["stem names a month or quarter without its year"]
    fixed = mcq("f1", "২০২৬ সালের নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", EXPORT_OPTIONS, 1)
    (q,) = validate_mcqs({"questions": [fixed]}, [EXPORTS], 3).questions
    assert q["options"][q["answer_index"]] == "৪ বিলিয়ন ডলার"
    assert q["explanation"] == EXPORTS["fact"]  # no model explanation: the fact itself
    assert explanation_with_source(q).endswith(" — সূত্র: X")


@pytest.mark.parametrize("stem, published, problem", [
    ("বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", "2026-12-03", "stem leaves out the month or quarter its fact states"),
    ("নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", "2026-12-03", "stem names a month or quarter without its year"),
    ("২০২৬ সালের নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", "2026-12-03", None),
    ("২০২৫ সালের নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", "2026-12-03", "stem states a number or year the fact does not"),
    ("২০২৫ সালের নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", "2026-11-20", "stem states a number or year the fact does not"),
    # Two months back, a yearless November could be either year: no year is implied.
    ("২০২৬ সালের নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?", "2027-01-05", "stem states a number or year the fact does not"),
])
def test_a_month_in_the_news_is_dated_with_the_story_year(stem, published, problem):
    assert stem_problem(stem, list(EXPORT_OPTIONS), {**EXPORTS, "published": published, "year": published[:4]}) == problem


@pytest.mark.parametrize("text, stem, published, problem", [
    # Last month's figures come out in January: December is last year's.
    ("ডিসেম্বরে রেমিট্যান্স ৩.২৪ বিলিয়ন ডলার।", "২০২৬ সালের ডিসেম্বরে রেমিট্যান্স কত ডলার আসে?", "2027-01-04", None),
    ("ডিসেম্বরে রেমিট্যান্স ৩.২৪ বিলিয়ন ডলার।", "২০২৭ সালের ডিসেম্বরে রেমিট্যান্স কত ডলার আসে?", "2027-01-04",
     "stem states a number or year the fact does not"),
    # The 12-04 weekly: a January hearing and an April forecast, from late-November stories, are next year's.
    ("২৫ জানুয়ারি শুনানি হবে।", "২০২৬ সালের জানুয়ারির কোন তারিখে শুনানি হবে?", "2026-11-28",
     "stem states a number or year the fact does not"),
    ("২৫ জানুয়ারি শুনানি হবে।", "২০২৭ সালের জানুয়ারির কোন তারিখে শুনানি হবে?", "2026-11-28",
     "stem states a number or year the fact does not"),
])
def test_only_the_publication_month_and_the_month_before_get_an_implied_year(text, stem, published, problem):
    f = fact("f1", text, published=published, year=published[:4])
    assert stem_problem(stem, ["১ বিলিয়ন ডলার", "২ বিলিয়ন ডলার", "৩.২৪ বিলিয়ন ডলার", "৪ বিলিয়ন ডলার"], f) == problem


def test_a_fact_with_a_month_of_unknown_year_is_not_quizzed():
    assert not quizzable("৫ জানুয়ারির মধ্যে মতামত দিতে হবে এবং ২৫ জানুয়ারি শুনানি হবে।", "2026-11-28")
    assert not quizzable("এপ্রিলের মধ্যে ১৯ মিলিয়নেরও বেশি আফগান খাদ্য অনিরাপত্তার মুখে পড়বে।", "2026-12-02")
    assert quizzable("নভেম্বরে পণ্য রপ্তানি ৪ বিলিয়ন ডলার।", "2026-12-02")  # last month: 2026
    assert quizzable("২০২৭ সালের ২৫ জানুয়ারি শুনানি হবে।", "2026-11-28")  # the year is stated
    assert not quizzable("নভেম্বরে পণ্য রপ্তানি ৪ বিলিয়ন ডলার।")  # no date known
    assert not quizzable("আগের বছরে বাংলাদেশের অবস্থান ছিল ১৩০তম।", "2026-12-02")
    assert not quizzable("আগামী ছয় মাসে ১৬টি হটস্পটে ক্ষুধা বাড়বে।", "2026-12-02")


def test_a_date_answer_needs_no_month_in_its_stem():
    f = fact("f1", "জাতীয় সংসদের অধিবেশন ১৫ নভেম্বর শুরু হয়।")
    q = mcq("f1", "জাতীয় সংসদের অধিবেশন কবে শুরু হয়?", ["১৫ নভেম্বর", "১ নভেম্বর", "২৫ নভেম্বর", "৫ ডিসেম্বর"], 0)
    assert validate_mcqs({"questions": [q]}, [f], 3).questions


def _founded(answer, name="সংস্থাটি", **kw):
    return fact("f1", f"{name} {answer} সালে প্রতিষ্ঠিত হয়।", "gk", gk_question=f"{name} কোন সালে প্রতিষ্ঠিত হয়?", gk_answers=[answer, ""], **kw)


def _asked_years(q):
    return [int(re.search(r"\d{4}", normalize_digits(o))[0]) for o in q["options"]], int(normalize_digits(q["options"][q["answer_index"]])[:4])


@pytest.mark.parametrize("options, idx, kept", [
    (["১৯৪৪", "১৯৪৫", "১৯৪৬", "১৯৪৮"], 0, False),  # World Bank, 11-23
    (["১৯৭১", "১৯৭২", "১৯৭৩", "১৯৭৪"], 1, False),  # Bangladesh Bank, weekly 11-27
    (["১৯৪৫", "১৯৪৯", "১৯৫০", "১৯৬১"], 2, False),  # UNHCR, 12-03
    (["১৯৭২ সালে", "১৯৭৪ সালে", "১৯৭৬ সালে", "১৯৭৮ সালে"], 1, False),  # JICA, a preview of 12-23
    (["২০২৩", "২০২৪", "২০২৫", "২০২৬"], 1, False),  # no year still to come
    (["১৯৫২", "১৯৬২", "১৯৭২", "১৯৮২"], 2, True),   # Bangladesh Bank, 11-24
])
def test_gk_year_distractors_within_two_years_give_way_to_years_further_off(options, idx, kept):
    answer = options[idx]
    raw = {"questions": [mcq("f1", "যেকোনো প্রশ্ন?", options, idx)]}
    out = validate_mcqs(raw, [_founded(answer, published="2026-12-22")], 3)
    (q,), (years, right) = out.questions, _asked_years(out.questions[0])
    assert q["options"][q["answer_index"]] == answer and (q["options"] == options) is kept
    assert years == sorted(set(years)) and all(y == right or abs(y - right) > 2 for y in years)
    assert max(years) <= 2026 and (kept or right < 1971 or min(years) >= 1971)
    assert {re.sub(r"\d", "", normalize_digits(o)) for o in q["options"]} == {re.sub(r"\d", "", normalize_digits(answer))}
    assert validate_mcqs(raw, [_founded(answer, published="2026-12-22")], 3).questions == out.questions  # the same at every try


def test_the_answer_is_not_always_at_the_same_place_among_such_years():
    ranks, steps = set(), set()
    for i in range(40):
        gk = _founded("১৯৯৫", f"সংস্থা {'কখগঘঙচছজঝট'[i % 10]}{'কখগঘ'[i // 10]}", published="2026-12-22")
        years, right = _asked_years(validate_mcqs({"questions": [mcq("f1", "?", ["১৯৯৪", "১৯৯৫", "১৯৯৬", "১৯৯৭"], 1)]}, [gk], 3).questions[0])
        ranks.add(years.index(right))
        steps.add(min(abs(y - right) for y in years if y != right))
    assert ranks == {0, 1, 2, 3} and len(steps) > 1


def test_a_year_in_words_of_its_own_still_costs_the_question():
    options = ["১৯৪৪ খ্রিষ্টাব্দ", "১৯৪৫ খ্রিষ্টাব্দ", "১৯৪৮ খ্রিষ্টাব্দ", "১৯৫০ খ্রিষ্টাব্দ"]
    out = validate_mcqs({"questions": [mcq("f1", "?", options, 0)]}, [_founded("১৯৪৪")], 3)
    assert not out.questions and out.reasons == ["a distractor year within 2 of the answer"]


def test_news_founding_year_distractors_one_year_away_give_way_too():
    f = fact("f1", "বাংলাদেশ সেতু কর্তৃপক্ষ ১৯৮৫ সালে প্রতিষ্ঠিত হয়।")
    q = "বাংলাদেশ সেতু কর্তৃপক্ষ কোন সালে প্রতিষ্ঠিত হয়?"
    years, right = _asked_years(validate_mcqs({"questions": [mcq("f1", q, ["১৯৮৪", "১৯৮৫", "১৯৯০", "১৯৯৫"], 1)]}, [f], 3).questions[0])
    assert right == 1985 and 1984 not in years and all(abs(y - right) > 1 for y in years if y != right)
    good = ["১৯৮২", "১৯৮৫", "১৯৮৮", "১৯৯১"]
    assert validate_mcqs({"questions": [mcq("f1", q, good, 1)]}, [f], 3).questions[0]["options"] == good


def test_a_figure_that_gives_itself_away_makes_room_for_the_models_spare_one():
    f = fact("f1", "২০২৬ সালের অক্টোবরে খেলাপি ঋণের হার ১৩.৫ শতাংশ।")
    item = mcq("f1", "২০২৬ সালের অক্টোবরে খেলাপি ঋণের হার কত?", ["১৩.৫ শতাংশ", "১২.৫ শতাংশ", "১৪.৫ শতাংশ", "৪৫.৮৫ শতাংশ"], 0)
    assert validate_mcqs({"questions": [item]}, [f], 3).reasons == ["a distractor is far outside the answer's range"]
    (q,) = validate_mcqs({"questions": [{**item, "extra_distractors": ["১১.৫ শতাংশ", "৭০ শতাংশ"]}]}, [f], 3).questions
    assert q["options"] == ["১১.৫ শতাংশ", "১২.৫ শতাংশ", "১৩.৫ শতাংশ", "১৪.৫ শতাংশ"] and q["answer_index"] == 2


@pytest.mark.parametrize("text, ordinal", [
    ("৪০০ মিলিয়ন ডলার", False), ("৩ মাস", False), ("৫০ মেগাওয়াট", False), ("১০ মিটার", False),
    ("১৩৪তম", True), ("১ম", True), ("২য়", True), ("২য়", True), ("৪র্থ", True), ("5th", True),
])
def test_ordinal_unit_matches_only_ordinals(text, ordinal):
    assert ("ordinal" in _units(text)) is ordinal


@pytest.mark.parametrize("answer, figure", [
    ("৪০০ মিলিয়ন ডলার", True), ("এক বছর", True), ("চার বছর", True), ("২৮ শতাংশ", True),
    ("১৯৭২", False), ("১৯৭২ সালে", False), ("১৩৪তম", False), ("১ ডিসেম্বর", False), ("নাজমুল হোসেন", False),
])
def test_what_counts_as_a_figure_question(answer, figure):
    assert _is_figure(answer) is figure


def test_figures_only_from_headline_indicators_and_at_most_one():
    facts = [
        fact("f1", "বিশ্বব্যাংক প্রকল্পে ৪০০ মিলিয়ন ডলার ঋণ দেবে।"),
        fact("f2", "চুক্তির মেয়াদ চার বছর।"),
        fact("f3", "২০২৬ সালের সেপ্টেম্বর শেষে খেলাপি ঋণের হার ৩৫.৭৩ শতাংশ।"),
        fact("f4", "২০২৬ সালের অক্টোবরে মূল্যস্ফীতি ৮.১৭ শতাংশ।"),
        fact("f5", "অর্থবছরে রাজস্ব আদায় ৩ লাখ ৭১ হাজার ৪০৪ কোটি টাকা।"),
    ]
    raw = [
        mcq("f1", "বিশ্বব্যাংক প্রকল্পে কত ঋণ দেবে?", ["৪০০ মিলিয়ন ডলার", "৩০০ মিলিয়ন ডলার", "৫০০ মিলিয়ন ডলার", "৬০০ মিলিয়ন ডলার"], 0),
        mcq("f2", "চুক্তির মেয়াদ কত?", ["চার বছর", "তিন বছর", "পাঁচ বছর", "ছয় বছর"], 0),
        mcq("f3", "২০২৬ সালের সেপ্টেম্বর শেষে খেলাপি ঋণের হার কত?", ["৩৫.৭৩ শতাংশ", "৩০.১২ শতাংশ", "৪০.৫৫ শতাংশ", "২৫.৩৩ শতাংশ"], 0),
        mcq("f4", "২০২৬ সালের অক্টোবরে মূল্যস্ফীতি কত?", ["৮.১৭ শতাংশ", "৭.১৭ শতাংশ", "৯.১৭ শতাংশ", "১০.১৭ শতাংশ"], 0),
        mcq("f5", "অর্থবছরে রাজস্ব আদায় কত?", ["৩ লাখ ৭১ হাজার ৪০৪ কোটি টাকা", "৩ লাখ ৫১ হাজার ৪০৪ কোটি টাকা",
                                             "৩ লাখ ৯১ হাজার ৪০৪ কোটি টাকা", "৪ লাখ ১১ হাজার ৪০৪ কোটি টাকা"], 0),
    ]
    out = validate_mcqs({"questions": raw}, facts, 3)
    assert [q["fact_id"] for q in out.questions] == ["f3"]  # the NPL ratio; inflation waits as a second figure
    assert out.reasons.count("a figure that is not a headline indicator") == 2
    assert "over-precise figure" in out.reasons and "enough 'how much' questions from the news" in out.reasons


@pytest.mark.parametrize("question, options, problem", [
    ("নিরাপত্তা পরিষদ কী ধরনের বৈঠক করবে?", ["জরুরি", "সাধারণ", "বার্ষিক", "উন্মুক্ত"], "question about a meeting"),
    ("চলতি বছর আসিয়ান কোথায় সম্মেলন করেছে?", ["ব্যাংকক", "জাকার্তা", "হ্যানয়", "ম্যানিলা"], "stem uses relative time"),
    ("আসিয়ান সম্পর্কে কোন বছরটি সঠিক?", ["১৯৬৭", "১৯৭৭", "১৯৮৭", "১৯৫৭"], "vague stem ('X সম্পর্কে কোনটি সঠিক?') with bare-number options"),
])
def test_stem_rules(question, options, problem):
    f = fact("f1", "আসিয়ান ১৯৬৭ সালে ব্যাংককে প্রতিষ্ঠিত হয়; নিরাপত্তা পরিষদ জরুরি বৈঠক ডেকেছে।")
    assert validate_mcqs({"questions": [mcq("f1", question, options, 0)]}, [f], 3).reasons == [problem]


@pytest.mark.parametrize("options, idx, problem", [
    (["শুধু ঢাকা", "শুধু চট্টগ্রাম", "শুধু খুলনা", "ঢাকা ও চট্টগ্রাম"], 3, "the distractors share a first word the answer lacks"),
    (["১০ শতাংশ পর্যন্ত", "১৫ শতাংশ পর্যন্ত", "২৫ দশমিক ৬২ শতাংশ", "২০ শতাংশ পর্যন্ত"], 3, "options differ in qualifier or number style"),
    (["১৩.৫ শতাংশ", "১২.৫ শতাংশ", "১৪.৫ শতাংশ", "৪৫.৮৫ শতাংশ"], 0, "a distractor is far outside the answer's range"),
    (["২.৪১ বিলিয়ন ডলার", "২.৪১ বিলিয়ন", "৩ বিলিয়ন ডলার", "৪ বিলিয়ন ডলার"], 0, "options mix units"),
    (["১ম", "২য়", "৩য়", "৪র্থ"], 3, None),  # small numbers are not "far outside"
    (["১ ডিসেম্বর", "১ নভেম্বর", "১০ ডিসেম্বর", "২৬ মার্চ"], 0, None),  # dates are compared as dates
    (["১ ডিসেম্বর", "১৯৭১", "১০ ডিসেম্বর", "২৬ মার্চ"], 0, "date answer but options that are not dates"),
])
def test_option_shape_rules(options, idx, problem):
    assert option_problem(options, idx) == problem


@pytest.mark.parametrize("question, options, problem", [
    # A number that names something (a metro line, an article, an amendment, a COP) is not a quantity.
    ("বাংলাদেশের প্রথম মেট্রোরেল লাইন কোনটি?", ["এমআরটি লাইন-৬", "এমআরটি লাইন-১", "এমআরটি লাইন-৫", "এমআরটি লাইন-৪"], None),
    ("সংবিধানের কোন অনুচ্ছেদে বিচার বিভাগের পৃথক্‌করণের নীতি আছে?", ["অনুচ্ছেদ ২২", "অনুচ্ছেদ ৭", "অনুচ্ছেদ ১১৬", "অনুচ্ছেদ ২৭"], None),
    ("সংবিধানের কোন অনুচ্ছেদে চিন্তা ও বিবেকের স্বাধীনতার নিশ্চয়তা আছে?", ["৩৯", "৭", "১৪৫", "২৭"], None),
    ("সংবিধানের কোন সংশোধনীতে তত্ত্বাবধায়ক সরকার ব্যবস্থা বাতিল হয়?", ["১৫তম সংশোধনী", "৪র্থ সংশোধনী", "১২তম সংশোধনী", "১৬তম সংশোধনী"], None),
    ("আজারবাইজানের বাকুতে কোন জলবায়ু সম্মেলন হয়?", ["কপ২৯", "কপ৯", "কপ২৬", "কপ২৮"], None),
    # A quantity still may not give itself away; 'অনলাইন' is not 'লাইন'.
    ("২০২৬ সালের অক্টোবরে খেলাপি ঋণের হার কত?", ["১৩.৫ শতাংশ", "১২.৫ শতাংশ", "১৪.৫ শতাংশ", "৪৫.৮৫ শতাংশ"], "a distractor is far outside the answer's range"),
    ("২০২৬ সালে অনলাইন লেনদেন কত শতাংশ বেড়েছে?", ["১৩.৫ শতাংশ", "১২.৫ শতাংশ", "১৪.৫ শতাংশ", "৪৫.৮৫ শতাংশ"], "a distractor is far outside the answer's range"),
])
def test_label_numbers_are_not_held_to_the_answers_range(question, options, problem):
    assert option_problem(options, 0, question) == problem


def test_a_label_answer_takes_the_models_extra_distractors():
    options = ["এমআরটি লাইন-৬", "এমআরটি লাইন-৩", "এমআরটি লাইন-৫", "এমআরটি লাইন-৪"]
    extra = _extra_distractors(["এমআরটি লাইন-১", "এমআরটি লাইন-২"], "বাংলাদেশের প্রথম মেট্রোরেল লাইন কোনটি?", options, 0, "gk")
    assert extra == ["এমআরটি লাইন-১", "এমআরটি লাইন-২"]


def test_numeric_answer_position_follows_a_hash_of_the_question():
    """Sorted options put the answer in the middle; with the model's extra
    distractors the answer sits at a rank fixed by the question's hash."""
    seen = set()
    for i in range(12):
        question = f"২০২৬ সালের অক্টোবরে রিজার্ভ কত? ({i})"
        q = {"question": question, "options": ["২৭.৩ বিলিয়ন ডলার", "২৪.১ বিলিয়ন ডলার", "৩০.২ বিলিয়ন ডলার", "৩৩.৫ বিলিয়ন ডলার"], "answer_index": 0}
        out = arrange_options(dict(q), ["২১.২ বিলিয়ন ডলার", "৩৬.৪ বিলিয়ন ডলার"])
        wanted = int(hashlib.sha256(question.encode("utf-8")).hexdigest(), 16) % 4
        assert out["answer_index"] == min(wanted, 2)  # three smaller values don't exist: rank 3 falls back to 2
        assert out["options"][out["answer_index"]] == "২৭.৩ বিলিয়ন ডলার" and len(out["options"]) == 4
        assert out == arrange_options(dict(q), ["২১.২ বিলিয়ন ডলার", "৩৬.৪ বিলিয়ন ডলার"])  # stable
        seen.add(out["answer_index"])
    assert len(seen) >= 2


# ------------------------------------------------------------------ GK quizzes ask what was verified

NATO = {"statement": "ন্যাটোর সদর দপ্তর বেলজিয়ামের ব্রাসেলসে অবস্থিত।", "question": "ন্যাটোর সদর দপ্তর কোথায় অবস্থিত?",
        "answer": "ব্রাসেলস", "answer_en": "Brussels", "kind": "place"}
NATO_OPTIONS = ["বেলজিয়ামের ব্রাসেলস", "ফ্রান্সের প্যারিস", "জার্মানির বার্লিন", "নেদারল্যান্ডসের দ্য হেগ"]


def test_gk_quiz_reuses_the_verified_question_and_answer():
    pool = build_fact_pool([story(gk=[NATO])])
    (gk,) = [f for f in pool if f["basis"] == "gk"]
    assert gk["gk_question"] == NATO["question"] and gk["gk_answers"] == ["ব্রাসেলস", "Brussels"]
    reworded = mcq(gk["fact_id"], "ন্যাটো সম্পর্কে কোনটি সঠিক?", NATO_OPTIONS, 0)
    (q,) = validate_mcqs({"questions": [reworded]}, pool, 3).questions
    assert q["question"] == NATO["question"] and q["explanation"] == NATO["statement"]
    poll = as_quiz_poll(q, 1)
    assert poll["explanation"].endswith(" — সাধারণ জ্ঞান, প্রতিবেদনের বাইরে") and len(poll["explanation"]) <= 200
    other = mcq(gk["fact_id"], NATO["question"], ["জেনেভা", "প্যারিস", "বার্লিন", "দ্য হেগ"], 0)
    assert validate_mcqs({"questions": [other]}, pool, 3).reasons == ["GK answer differs from the verified answer"]
    founded = {**gk, "fact": "ন্যাটো ১৯৪৯ সালে গঠিত হয়।", "evidence": "ন্যাটো ১৯৪৯ সালে গঠিত হয়।",
               "gk_question": "ন্যাটো কোন সালে গঠিত হয়?", "gk_answers": ["১৯৪৯", "1949"]}
    assert validate_mcqs({"questions": [mcq(gk["fact_id"], "?", ["১৯৪৯ সাল", "১৯৫৯", "১৯৬৯", "১৯৭৯"], 0)]},
                         [founded], 3).questions  # '১৯৪৯ সাল' states the verified '১৯৪৯'


def test_the_model_sees_the_verified_question_and_the_checker_never_sees_the_key(settings):
    pool = build_fact_pool([story(gk=[NATO])])
    fid = pool[0]["fact_id"]
    def check(request):  # keys the arranged options blind, as a reviewer would
        idx = request.payload["items"][0]["options"].index(NATO_OPTIONS[0])
        return {"answers": [{"id": "q1", "answer_index": idx, "defensible": [idx], "supported": True, "sure": True}]}

    prov = ScriptedProvider([{"questions": [mcq(fid, "", NATO_OPTIONS, 0)]}, check])
    out = generate_mcqs_from_pool(build_client(settings, prov, sleep=no_sleep), pool, 1)
    assert [r.task for r in prov.requests] == ["mcq", "mcq_check"]
    shown = prov.requests[0].payload["facts"][0]
    assert shown["question"] == NATO["question"] and shown["answer"] == "ব্রাসেলস"
    (item,) = prov.requests[1].payload["items"]
    assert "answer_index" not in item and "fact" not in item  # GK is judged from the reviewer's own knowledge
    assert out.questions and out.checked_by == "scripted"


def test_the_quiz_models_see_the_story_date_that_dates_a_month(settings):
    """'নভেম্বরে' in a fact gets its year from the story: the writer sees the
    news fact's 'published' date, the checker the headline and that date."""
    nato = fact("f2", NATO["statement"], "gk", gk_question=NATO["question"], gk_answers=["ব্রাসেলস", "Brussels"])
    stem = "২০২৬ সালের নভেম্বরে বাংলাদেশের পণ্য রপ্তানি কত ডলারে পৌঁছায়?"

    def check(request):
        idx = request.payload["items"][0]["options"].index("৪ বিলিয়ন ডলার")
        return {"answers": [_key_ok(1, idx)]}

    prov = ScriptedProvider([{"questions": [mcq("f1", stem, EXPORT_OPTIONS, 1)]}, check])
    out = generate_mcqs_from_pool(build_client(settings, prov, sleep=no_sleep), [{**EXPORTS, "published": "2026-12-03"}, nato], 1)
    shown = {f["fact_id"]: f for f in prov.requests[0].payload["facts"]}
    assert shown["f1"]["published"] == "2026-12-03" and "published" not in shown["f2"]
    (item,) = prov.requests[1].payload["items"]
    assert (item["fact"], item["headline"], item["published"]) == (EXPORTS["fact"], EXPORTS["story"], "2026-12-03")
    assert '"published"' in prov.requests[0].system and '"published"' in prov.requests[1].system
    assert [q["question"] for q in out.questions] == [stem]


# ------------------------------------------------------------------ 30-day quiz memory


def test_mcq_memory_is_written_on_delivery_and_pruned_after_30_days():
    state: dict = {}
    record_mcqs(state, "2026-12-03", [])
    assert "mcq_history" not in state  # no quiz delivered: an old state is left as it was
    gk_key = {"a": "brussels", "q": "ন্যাটোর সদর দপ্তর কোথায় অবস্থিত"}
    record_mcqs(state, "2026-11-01", [{"key": {"f": "পুরোনো তথ্য"}}])
    record_mcqs(state, "2026-12-03", [{"key": gk_key}, {"key": gk_key}, {"question": "no key"}])
    assert state["mcq_history"] == [{"date": "2026-12-03", **gk_key}]  # 11-01 is past 30 days; one entry per quiz
    assert recent_mcqs(state, date(2026, 12, 4)) == state["mcq_history"]
    assert recent_mcqs(state, date(2027, 1, 10)) == []


def test_a_fact_quizzed_in_the_last_30_days_is_not_asked_again():
    gk = {"basis": "gk", "story": "x", "fact": NATO["statement"], "gk_question": NATO["question"], "gk_answers": ["ব্রাসেলস", "Brussels"]}
    article = {"basis": "article", "story": "y", "fact": "বাংলাদেশ মানব উন্নয়ন সূচকে ১৩০তম।"}
    asked = {**gk, "gk_question": "ন্যাটোর সদর দপ্তর কোথায়?"}  # sent with a slightly different wording
    history = [{"date": "2026-12-01", **fact_key(asked)}, {"date": "2026-12-01", **fact_key(article)}]
    assert asked_before(gk, history) and asked_before(article, history)
    assert not asked_before({**gk, "gk_question": "ন্যাটো কোন সালে গঠিত হয়?", "gk_answers": ["১৯৪৯", "1949"]}, history)
    st = story(facts=["বাংলাদেশ মানব উন্নয়ন সূচকে ১৩০তম।", "জাতিসংঘের মহাসচিব আন্তোনিও গুতেরেস ঢাকা সফর করেন।"], gk=[NATO])
    pool = build_fact_pool([st], history)
    assert [f["fact"] for f in pool] == ["জাতিসংঘের মহাসচিব আন্তোনিও গুতেরেস ঢাকা সফর করেন।"]


def test_quizzes_sent_before_the_memory_existed_count_too():
    """Old editions (kept 30 days) carry their quizzes without keys: matched
    by answer and question (GK) or by story and answer (news); nothing is
    written to the state for them."""
    state = {"editions": {"2026-12-03": {"date": "2026-12-03", "status": "delivered", "mcqs": [
        {"question": "জাতিসংঘের শরণার্থী সংস্থা ইউএনএইচসিআর কোন সালে প্রতিষ্ঠিত হয়?", "options": ["১৯৪৫", "১৯৫০", "১৯৬০", "১৯৭২"],
         "answer_index": 1, "basis": "gk", "source_story": "ইয়েমেনে খাদ্যসংকট"},
        {"question": "২০২৬ সালের নভেম্বরে রপ্তানি কত?", "options": list(EXPORT_OPTIONS), "answer_index": 1, "basis": "article",
         "source_story": EXPORTS["story"]}]}}}
    history = recent_mcqs(state, date(2026, 12, 4))
    unhcr = {"basis": "gk", "story": "অন্য খবর", "fact": "জাতিসংঘের শরণার্থী সংস্থা ইউএনএইচসিআর ১৯৫০ সালে প্রতিষ্ঠিত হয়।",
             "gk_question": "জাতিসংঘের শরণার্থী সংস্থা ইউএনএইচসিআর কোন সালে প্রতিষ্ঠিত হয়?", "gk_answers": ["১৯৫০", "1950"]}
    assert asked_before(unhcr, history) and asked_before(EXPORTS, history)
    assert not asked_before({**EXPORTS, "story": "অন্য খবর"}, history)
    assert "mcq_history" not in state


def test_old_quizzes_with_a_vague_or_garbled_stem_count_too():
    """Polls of 11-19..12-01, sent without keys: a vague or reworded stem is
    matched by its subject, a garbled one by its story; the answer must match."""
    def poll(day, question, answer, story_h):
        return day, {"date": day, "status": "delivered", "mcqs": [
            {"question": question, "options": [answer, "ক", "খ", "গ"], "answer_index": 0, "basis": "gk", "source_story": story_h}]}

    bb_story, iedcr_story = "নীতিগত সুদহার আরও কমাতে পারে বাংলাদেশ ব্যাংক: গভর্নর", "রাজধানীতে হুপিং কাশি শনাক্ত"
    state = {"editions": dict([
        poll("2026-11-19", "বিশ্ব স্বাস্থ্য সংস্থা (WHO) সম্পর্কে কোনটি সঠিক?", "WHO ১৯৪৮ সালে প্রতিষ্ঠিত হয়", "WHO-র সতর্কতা"),
        poll("2026-11-29", "বাংলাদেশ ব্যাংক সম্পর্কে নিচের কোনটি সঠিক?", "বাংলাদেশের কেন্দ্রীয় ব্যাংক হিসেবে ১৯৭২ সালে প্রতিষ্ঠিত হয়", bb_story),
        poll("2026-11-30", "রাজধানীতে শনাক্ত হুপিং কাশির টিকা বিষয়ে আইইডিসিআর-এর পূর্ণরূপ কী?",
             "ইনস্টিটিউট অব এপিডেমিওলজি, ডিজিজ কন্ট্রোল অ্যান্ড রিসার্চ", iedcr_story),
        poll("2026-12-01", "এইডস দিবস প্রতি বছর কোন তারিখে পালিত হয়?", "১ ডিসেম্বর", "এইডস নির্মূলে জাতিসংঘের সতর্কতা"),
    ])}
    history = recent_mcqs(state, date(2026, 12, 4))
    assert len(history) == 4
    assert asked_before(gk_fact("বিশ্ব স্বাস্থ্য সংস্থা কোন সালে প্রতিষ্ঠিত হয়?", "1948", "অন্য খবর", "১৯৪৮"), history)
    assert asked_before(gk_fact("বাংলাদেশ ব্যাংক কোন সালে প্রতিষ্ঠিত হয়?", "1972", bb_story, "১৯৭২ সাল"), history)
    assert asked_before(gk_fact("বিশ্ব এইডস দিবস কবে পালিত হয়?", "1 December", "অন্য খবর", "১ ডিসেম্বর"), history)
    assert asked_before(gk_fact("আইইডিসিআর-এর পূর্ণরূপ কী?", "Institute of Epidemiology, Disease Control and Research", iedcr_story,
                                "ইনস্টিটিউট অব এপিডেমিওলজি, ডিজিজ কন্ট্রোল অ্যান্ড রিসার্চ"), history)
    # Another subject with the same answer, or the same story with another answer, is another fact.
    assert not asked_before(gk_fact("গণহত্যা প্রতিরোধ ও শাস্তির আন্তর্জাতিক সনদ কোন সালে গৃহীত হয়?", "1948", "অন্য খবর", "১৯৪৮"), history)
    assert not asked_before(gk_fact("আইইডিসিআর কোন সালে প্রতিষ্ঠিত হয়?", "1976", iedcr_story, "১৯৭৬"), history)


def test_delivery_records_the_quiz_and_a_dry_run_does_not(make_pipeline, settings):
    dry = make_pipeline(dry_run=True)
    dry.run(now=NOW)
    assert "mcq_history" not in dry.store.load()  # an old state without the memory loads and runs unchanged
    r = make_pipeline(telegram=FakeTelegram()).run(now=NOW)
    history = make_pipeline().store.load()["mcq_history"]
    assert r.outcome == "delivered" and r.mcqs == 3 and len(history) == 3
    assert all(h["date"] == "2026-10-23" and ("f" in h or "a" in h) for h in history)


def test_the_friday_weekly_never_repeats_that_editions_daily_quiz(make_pipeline, monkeypatch):
    """Today's quiz is recorded only on delivery, after the weekly is built: it
    is passed in and always left out of the weekly pool, however small."""
    pools = []
    monkeypatch.setattr("app.pipeline.generate_mcqs_from_pool", lambda _client, pool, _count, **_kw: pools.append(pool) or McqOutcome())
    pipe = make_pipeline()
    pipe.s = replace(pipe.s, revision=replace(pipe.s.revision, weekly_day="Friday"))
    pipe.state = pipe.store.load()
    constitution = {"statement": "বাংলাদেশের সংবিধান ১৯৭২ সালে গৃহীত হয়।", "question": "বাংলাদেশের সংবিধান কোন সালে গৃহীত হয়?",
                    "answer": "১৯৭২", "answer_en": "1972", "kind": "year"}
    st = story(gk=[constitution, NATO])
    pool = build_fact_pool([st])
    (fid,) = [f["fact_id"] for f in pool if f["gk_question"] == constitution["question"]]
    (daily,) = validate_mcqs({"questions": [mcq(fid, "", ["১৯৭২", "১৯৬৮", "১৯৭৫", "১৯৭৯"], 0)]}, pool, 3).questions
    friday = NOW.date()  # 2026-10-23
    pipe._weekly(friday, [st], False)
    pipe._weekly(friday, [st], False, [daily])
    # The revision shows one GK line per storyline (revision.GK_PER_THREAD) and
    # quizzes only what it shows: here the constitution item.
    assert [f["gk_question"] for f in pools[0] if f["basis"] == "gk"] == [constitution["question"]]
    assert [f["gk_question"] for f in pools[1] if f["basis"] == "gk"] == []


def test_a_weekly_quiz_emptied_by_the_answer_key_check_is_reported(make_pipeline, monkeypatch):
    """Only the daily quiz's rejection was reported; the weekly one went out
    without its MCQs and no run error (review of 12-03)."""
    monkeypatch.setattr("app.pipeline.generate_mcqs_from_pool",
                        lambda *_a, **_kw: McqOutcome(checked_by="gemini", check_rejected_all=True))
    pipe = make_pipeline()
    pipe.s = replace(pipe.s, revision=replace(pipe.s.revision, weekly_day="Friday"))
    pipe.state = pipe.store.load()
    pipe._weekly(NOW.date(), [story(gk=[NATO])], False)
    assert "Weekly MCQ answer-key check (gemini) rejected every shortlisted question" in pipe.errors


# ------------------------------------------------------------------ graceful degradation of the extra calls

ITEM = {"story": "s1", "statement": GOOD_GK[3][0], "question": GOOD_GK[3][1], "answer": "১৯৯৭", "answer_en": "1997", "kind": "year"}
CHECK_OK = {"answers": [{"id": "g1", "answer_en": "1997", "sure": True, "static": True, "alternatives": []}]}


def test_unaudited_gk_is_dropped_when_the_audit_fails(settings):
    prov = ScriptedProvider([{"items": [ITEM]}, CHECK_OK, "not json", "still not json"])
    out = enrich_static_gk(build_client(settings, prov, sleep=no_sleep), [story()], second_round=False, today=TODAY)
    assert out.items == {} and any(r.startswith("audit failed") for r in out.rejected)


def test_audit_is_skipped_and_its_items_dropped_when_the_budget_is_low(settings):
    low = replace(settings, llm=replace(settings.llm, max_calls_per_run=4))
    prov = ScriptedProvider([{"items": [ITEM]}, CHECK_OK])
    out = enrich_static_gk(build_client(low, prov, sleep=no_sleep), [story()], today=TODAY)
    assert [r.task for r in prov.requests] == ["static_gk", "static_gk_check"]
    assert out.items == {} and any(r.startswith("audit skipped (model budget low)") for r in out.rejected)


def test_audit_verdicts_decide(settings):
    second = {**ITEM, "statement": GOOD_GK[8][0], "question": GOOD_GK[8][1], "answer": "১৯৪৮", "answer_en": "1948"}
    check = {"answers": [CHECK_OK["answers"][0], {"id": "g2", "answer_en": "1948", "sure": True, "static": True}]}
    audit = {"items": [{"id": "a1", **AUDIT_OK}, {"id": "a2", **AUDIT_OK, "contested": True}]}
    prov = ScriptedProvider([{"items": [ITEM, second]}, check, audit])
    out = enrich_static_gk(build_client(settings, prov, sleep=no_sleep), [story()], second_round=False, today=TODAY)
    assert [g["statement"] for g in out.items["e1"]] == [ITEM["statement"]]
    assert out.proposed_by == out.checked_by == out.audited_by == "scripted"


NAME_FACTS = [fact(f"f{i}", text) for i, text in enumerate(
    ["বাংলাদেশ ব্যাংকের গভর্নর আহসান এইচ মনসুর", "কপ৩১ সম্মেলন তুরস্কের আন্তালিয়ায় অনুষ্ঠিত হয়", "আইসিসির প্রধান কৌঁসুলি করিম খান",
     "নতুন প্রধান বিচারপতি সৈয়দ রেফাত আহমেদ"], start=1)]
NAME_MCQS = {"questions": [
    mcq("f1", "বাংলাদেশ ব্যাংকের গভর্নর কে?", ["আহসান এইচ মনসুর", "আবদুর রউফ তালুকদার", "ফজলে কবির", "আতিউর রহমান"], 0),
    mcq("f2", "কপ৩১ সম্মেলন কোন দেশে অনুষ্ঠিত হয়?", ["তুরস্ক", "ব্রাজিল", "আজারবাইজান", "মিসর"], 0),
    mcq("f3", "আইসিসির প্রধান কৌঁসুলি কে?", ["করিম খান", "ফাতু বেনসুদা", "লুইস মোরেনো ওকাম্পো", "সার্জ ব্রামার্টজ"], 0),
    mcq("f4", "নতুন প্রধান বিচারপতি কে?", ["সৈয়দ রেফাত আহমেদ", "ওবায়দুল হাসান", "হাসান ফয়েজ সিদ্দিকী", "মোহাম্মদ আশফাকুল ইসলাম"], 0),
]}


def _key_ok(i, idx=0, **kw):
    return {"id": f"q{i}", "answer_index": idx, "defensible": [idx], "supported": True, "sure": True, **kw}


def test_answer_key_check_drops_ambiguous_questions_and_a_spare_fills_in(settings):
    def check(request):  # keyed blind: the options arrive already arranged
        items = request.payload["items"]
        idx = [it["options"].index(NAME_MCQS["questions"][i]["options"][0]) for i, it in enumerate(items)]
        answers = [_key_ok(i + 1, idx[i]) for i in range(len(items))]
        answers[1]["defensible"] = [idx[1], (idx[1] + 1) % 4]  # a second defensible option
        return {"answers": answers}

    prov = ScriptedProvider([NAME_MCQS, check])
    out = generate_mcqs_from_pool(build_client(settings, prov, sleep=no_sleep), NAME_FACTS, 3)
    assert len(prov.requests[1].payload["items"]) == 4  # the three best plus a spare
    assert [q["fact_id"] for q in out.questions] == ["f1", "f3", "f4"]
    assert "answer-key check: another option is defensible" in out.reasons


OPTS = [["ঢাকা", "খুলনা", "রাজশাহী", "সিলেট"], ["১৯৭১", "১৯৭২", "১৯৭৩", "১৯৭৫"], ["জাতিসংঘ", "আসিয়ান", "সার্ক", "ওআইসি"]]
KEYS = [{"answer_index": 0, "options": OPTS[0]}, {"answer_index": 3, "options": OPTS[1]}, {"answer_index": 1, "options": OPTS[2]}]


@pytest.mark.parametrize("entry", [
    lambda i, k: {"id": str(i), "answer_index": k, "defensible": [k], "supported": True, "sure": True},  # '1' for 'q1'
    lambda i, k: {"id": f"Q{i}", "answer_index": str(k), "defensible": [str(k)], "supported": True, "sure": True},
    lambda i, k: {"id": f"q{i}", "answer_index": k, "defensible": k, "supported": True, "sure": True},  # a bare index
    lambda i, k: {"id": f"q{i}", "answer_index": k, "defensible": [], "supported": True, "sure": True},  # "only the key"
    lambda i, k: {"id": f"q{i}", "answer_index": k, "defensible": [k], "sure": True},  # 'supported' left out
    lambda i, k: {"id": f"q{i}", "answer_index": k, "supported": "true", "sure": "true"},  # 'defensible' left out
    lambda i, k: {"id": f"q{i}", "answer_index": k + 1, "defensible": [k + 1], "supported": True, "sure": True},  # from 1
    lambda i, k: {"id": f"q{i}", "answer_index": k, "defensible": f"[{k}]", "supported": True, "sure": True},  # a string
    lambda i, k: {"id": f"q{i}", "answer_index": k, "defensible": "[]", "supported": True, "sure": True},
    # The copied option text settles the count, and names the option on its own.
    lambda i, k: {"id": f"q{i}", "answer_index": k + 1, "answer": OPTS[i - 1][k], "defensible": [k + 1], "supported": True, "sure": True},
    lambda i, k: {"id": f"q{i}", "answer": f" {OPTS[i - 1][k]}। ", "supported": True, "sure": True},
    lambda i, k: {"id": f"q{i}", "answer_index": k, "defensible": [OPTS[i - 1][k]], "supported": True, "sure": True},
    lambda i, k: {"id": f"q{i}", "answer_index": k, "defensible": "the key alone", "supported": True, "sure": True},  # 'sure' decides
])
def test_answer_key_check_reads_format_slips_as_meant(entry):
    """A systematic slip in the check's reply once emptied both quizzes (review of 12-04)."""
    reply = {"answers": [entry(i, c["answer_index"]) for i, c in enumerate(KEYS, start=1)]}
    kept, reasons = verify_mcqs(reply, KEYS)
    assert kept == KEYS and reasons == []


def test_a_reply_counted_from_1_is_read_from_1_without_a_4():
    """Keys 1, 2, 0 counted from 1 are 2, 3, 1: no 4 to give it away, and read
    from 0 they emptied the quiz (review of 12-03). Read from 1 they agree with
    every key; read from 0, with none."""
    keys = [{"answer_index": 1}, {"answer_index": 2}, {"answer_index": 0}]
    reply = {"answers": [_key_ok(i, c["answer_index"] + 1) for i, c in enumerate(keys, start=1)]}
    assert verify_mcqs(reply, keys) == (keys, [])
    one_disputed = {"answers": [_key_ok(1, 2), _key_ok(2, 3), _key_ok(3, 2)]}  # q3: the second option, not the first
    assert verify_mcqs(one_disputed, keys) == (keys[:2], ["answer-key check marked another option"])
    # One agreement read from 1 is not enough to override the count asked for.
    assert verify_mcqs({"answers": [_key_ok(1, 2)]}, keys[:1]) == ([], ["answer-key check marked another option"])


def test_answer_key_check_still_rejects_what_it_disputes():
    reply = {"answers": [
        _key_ok(1, 1),  # another option marked
        _key_ok(2, 3, defensible=[3, 0]),  # a second defensible option
        _key_ok(3, 1, sure=False),
    ]}
    kept, reasons = verify_mcqs(reply, KEYS)
    assert kept == [] and reasons == ["answer-key check marked another option", "answer-key check: another option is defensible",
                                      "answer-key check: unsupported or unsure"]
    assert verify_mcqs({"answers": [_key_ok(1, 0, supported=False)]}, KEYS[:1])[0] == []
    # Counted from 0 when a 0 appears, even next to a 4 (an out-of-range index is just wrong).
    assert verify_mcqs({"answers": [_key_ok(1, 0), _key_ok(2, 4)]}, KEYS[:2])[1] == ["answer-key check marked another option"]
    # The option named by its text wins over an index that agrees with the key.
    assert verify_mcqs({"answers": [_key_ok(1, 0, answer=OPTS[0][2])]}, KEYS[:1]) == ([], ["answer-key check marked another option"])
    # Every key disputed by the next option, its text copied: counted from 0, not read as agreement from 1.
    nexts = {"answers": [_key_ok(i, c["answer_index"] + 1, answer=OPTS[i - 1][c["answer_index"] + 1]) for i, c in [(1, KEYS[0]), (3, KEYS[2])]]}
    assert verify_mcqs(nexts, [KEYS[0], KEYS[1], KEYS[2]])[0] == []
    # An id answered twice, differently, is no answer.
    twice = {"answers": [_key_ok(1, 0), _key_ok(1, 2), _key_ok(2, 3)]}
    assert verify_mcqs(twice, KEYS[:2]) == ([KEYS[1]], ["answer-key check gave conflicting answers"])


@pytest.mark.parametrize("reply", [
    {"answers": [{"id": "x", "answer_index": 0}]}, {"answers": [{"id": "q1", "answer_index": None}]}, {"answers": []},
    {"answers": [_key_ok(7)]},  # ids that are not on the shortlist
    {"answers": [{"id": "q1", "answer_index": "²"}]},  # a digit int() refuses: unreadable, not a crash
    {"answers": [_key_ok(1, 0), _key_ok(1, 1)]},  # every answer contradicted
    {"answers": [{"id": "q1", "answer": "চট্টগ্রাম"}]},  # names no option
])
def test_an_answer_key_reply_with_nothing_usable_is_an_invalid_response(reply):
    with pytest.raises(InvalidResponseError):
        verify_mcqs(reply, KEYS)


def test_rule_checked_questions_ship_when_the_check_reply_is_unusable(settings):
    prov = ScriptedProvider([NAME_MCQS, {"answers": [{"id": "first", "key": "A"}]}, {"answers": [{"id": "first", "key": "A"}]}])
    out = generate_mcqs_from_pool(build_client(settings, prov, sleep=no_sleep), NAME_FACTS, 3)
    assert [q["fact_id"] for q in out.questions] == ["f1", "f2", "f3"] and out.checked_by == "" and not out.check_rejected_all


def test_a_check_that_rejects_the_whole_shortlist_is_reported(settings):
    def check(request):  # the next option each time, named by its text: counted from 0, every key disputed
        answers = []
        for i, it in enumerate(request.payload["items"], start=1):
            idx = (it["options"].index(NAME_MCQS["questions"][i - 1]["options"][0]) + 1) % 4
            answers.append(_key_ok(i, idx, answer=it["options"][idx]))
        return {"answers": answers}

    out = generate_mcqs_from_pool(build_client(settings, ScriptedProvider([NAME_MCQS, check]), sleep=no_sleep), NAME_FACTS, 3)
    assert out.questions == [] and out.check_rejected_all


def test_rule_checked_questions_ship_when_the_answer_key_check_cannot_run(settings):
    prov = ScriptedProvider([NAME_MCQS, QuotaExhaustedError("daily quota")])
    out = generate_mcqs_from_pool(build_client(settings, prov, sleep=no_sleep), NAME_FACTS, 3)
    assert [q["fact_id"] for q in out.questions] == ["f1", "f2", "f3"] and out.checked_by == ""
    tight = replace(settings, llm=replace(settings.llm, max_calls_per_run=1))
    prov = ScriptedProvider([NAME_MCQS])
    out = generate_mcqs_from_pool(build_client(tight, prov, sleep=no_sleep), NAME_FACTS, 3)
    assert len(prov.requests) == 1 and len(out.questions) == 3  # no budget left: the check is skipped, not failed


def test_check_calls_prefer_the_second_model_and_survive_its_failure():
    openai = named(ScriptedProvider(['{"from": "openai"}']), "openai")
    gemini = named(ScriptedProvider(['{"from": "gemini"}', QuotaExhaustedError("daily quota")]), "gemini")
    fc = FallbackClient([client(openai), client(gemini)])
    req = LLMRequest(task="mcq_check", system="s", prompt="p", prefer_provider="gemini")
    assert fc.generate_json(req) == {"from": "gemini"} and fc.last_provider == "gemini"
    assert fc.generate_json(req) == {"from": "openai"} and fc.last_provider == "openai"  # never fails the run
    assert not fc.fallback_used and "gemini" in fc.disabled  # no "fallback model" notice for readers
    usage = fc.usage()
    assert usage["gemini"]["tasks"] == {"mcq_check": 1} and usage["openai"]["tasks"] == {"mcq_check": 1}


def test_a_check_that_falls_back_leaves_the_main_model_the_calls_kept_for_later():
    """The gates count a check bound for Gemini as free for OpenAI; when Gemini
    failed, the check took the OpenAI call kept for the weekly quiz (review of 12-03)."""
    openai = named(ScriptedProvider(['{"from": "openai"}'] * 3), "openai")
    gemini = named(ScriptedProvider([QuotaExhaustedError("daily quota")]), "gemini")
    fc = FallbackClient([client(openai, max_calls=2), client(gemini)])
    check = LLMRequest(task="static_gk_check", system="s", prompt="p", prefer_provider="gemini", keep_calls=2)
    with pytest.raises(CallsKeptError):
        fc.generate_json(check)
    assert openai.requests == [] and "openai" not in fc.disabled and not fc.quota_exhausted
    assert fc.generate_json(LLMRequest(task="mcq", system="s", prompt="p")) == {"from": "openai"}  # still there for the quiz
    # With enough calls left (or nothing kept), the check falls back as before.
    roomy = FallbackClient([client(named(ScriptedProvider(['{"from": "openai"}']), "openai"), max_calls=3),
                            client(named(ScriptedProvider([QuotaExhaustedError("daily quota")]), "gemini"))])
    assert roomy.generate_json(check) == {"from": "openai"}


def test_a_check_model_with_temporary_errors_steps_aside_but_can_still_stand_in():
    """A 503 storm on an optional check call once disabled Gemini, so it could
    not stand in when OpenAI then ran out of credit (review of 12-04)."""
    openai = named(ScriptedProvider(['{"from": "openai"}', QuotaExhaustedError("insufficient_quota")]), "openai")
    gemini = named(ScriptedProvider([TransientLLMError("503")] * 3 + ['{"from": "gemini"}']), "gemini")
    fc = FallbackClient([client(openai), client(gemini)])
    check = LLMRequest(task="mcq_check", system="s", prompt="p", prefer_provider="gemini")
    assert fc.generate_json(check) == {"from": "openai"}  # Gemini failed after its retries
    assert "gemini" not in fc.disabled and "gemini" in fc.demoted and fc.provider_for("gemini") == "openai"
    mcq = LLMRequest(task="mcq", system="s", prompt="p")
    assert fc.generate_json(mcq) == {"from": "gemini"} and fc.fallback_used  # OpenAI out of credit: Gemini stands in
    assert "openai" in fc.disabled


def test_unusable_check_replies_stop_the_check_model_being_tried_first():
    openai = named(ScriptedProvider(['{"from": "openai"}'] * 3), "openai")
    gemini = named(ScriptedProvider(["not json", "still not json", '{"from": "gemini"}']), "gemini")
    fc = FallbackClient([client(openai), client(gemini)])
    check = LLMRequest(task="mcq_check", system="s", prompt="p", prefer_provider="gemini")
    assert fc.generate_json(check) == {"from": "openai"} and "gemini" in fc.demoted
    assert fc.generate_json(check) == {"from": "openai"}  # straight to OpenAI: no more slow, unusable tries
    assert len(gemini.requests) == 2 and not fc.fallback_used


def test_budget_gates_count_the_check_calls_on_the_check_model():
    openai = named(ScriptedProvider([]), "openai")
    gemini = named(ScriptedProvider([]), "gemini")
    fc = FallbackClient([client(openai, max_calls=3), client(gemini, max_calls=36)])
    assert fc.remaining_calls_for("openai") == 3 and fc.remaining_calls_for("gemini") == 36
    assert calls_fit(fc, own=3, checks=2, prefer="gemini")  # the GK check and audit go to Gemini
    assert not calls_fit(fc, own=3, checks=2)  # all five on OpenAI
    assert not calls_fit(fc, own=4, checks=0, prefer="gemini")
    fc.demoted["gemini"] = "unusable replies"
    assert not calls_fit(fc, own=3, checks=2, prefer="gemini")  # the checks would run on OpenAI now
    single = client(named(ScriptedProvider([]), "openai"), max_calls=5)
    assert calls_fit(single, own=3, checks=2, prefer="gemini") and not calls_fit(single, own=4, checks=2, prefer="gemini")


def test_the_daily_check_keeps_the_weekly_quiz_call_only_when_it_runs_on_the_main_model():
    from app.questions import _check_fits

    openai = named(ScriptedProvider([]), "openai")
    gemini = named(ScriptedProvider([]), "gemini")
    fc = FallbackClient([client(openai, max_calls=1), client(gemini, max_calls=36)])
    assert _check_fits(fc, "gemini", reserve=1)  # on Gemini: costs OpenAI nothing
    assert _check_fits(fc, "", reserve=0) and not _check_fits(fc, "", reserve=1)  # on OpenAI: keeps its last call
    fc.demoted["gemini"] = "unusable replies"
    assert not _check_fits(fc, "gemini", reserve=1)
    single = client(named(ScriptedProvider([]), "openai"), max_calls=2)
    assert _check_fits(single, "gemini", reserve=1) and not _check_fits(single, "gemini", reserve=2)


def test_static_gk_leaves_room_for_the_weekly_quiz_on_its_day(settings, sources, monkeypatch):
    from app.__main__ import SAMPLE_DIR, offline_article_fetcher
    from app.state import StateStore

    pipe = Pipeline(settings, sources, StateStore(settings.state_path), build_client(settings, MockProvider(), sleep=no_sleep),
                    offline_article_fetcher(settings, SAMPLE_DIR / "articles"))
    asked = []
    monkeypatch.setattr("app.pipeline.calls_fit", lambda client, own, checks=0, prefer="": asked.append((own, checks)) or False)
    stories = [{"event_id": "e1", "analysis": {}}]
    pipe._enrich(stories, TODAY)
    pipe._enrich(stories, TODAY, weekly_quiz=True)
    assert asked == [(2, 3), (3, 4)]  # the proposal and quiz (+ weekly quiz); GK check, audit, quiz check (+ weekly check)
    friday = date(2026, 12, 4)
    assert not pipe._weekly_quiz_due(friday, manual=False)  # the test settings have no weekly day
    pipe.s = replace(pipe.s, revision=replace(pipe.s.revision, weekly_day="Friday"))
    assert pipe._weekly_quiz_due(friday, manual=False)
    assert not pipe._weekly_quiz_due(friday, manual=True) and not pipe._weekly_quiz_due(friday - timedelta(days=1), manual=False)
    pipe.s = replace(pipe.s, revision=replace(pipe.s.revision, weekly_mcqs=0))
    assert not pipe._weekly_quiz_due(friday, manual=False)


def test_pipeline_sends_the_check_calls_to_the_second_model(settings, sources):
    from app.__main__ import SAMPLE_DIR, offline_article_fetcher
    from app.state import StateStore

    llm = FallbackClient([build_client(settings, named(MockProvider(), "openai"), sleep=no_sleep),
                          build_client(settings, named(MockProvider(), "gemini"), sleep=no_sleep)])
    tg = FakeTelegram()
    pipe = Pipeline(settings, sources, StateStore(settings.state_path), llm, offline_article_fetcher(settings, SAMPLE_DIR / "articles"),
                    telegram=tg, offline_feed_dir=SAMPLE_DIR / "feeds")
    result = pipe.run(now=NOW)
    assert result.outcome == "delivered" and result.mcqs == 3
    assert set(result.llm_usage["gemini"]["tasks"]) == {"static_gk_check", "static_gk_audit", "mcq_check"}
    assert {"static_gk", "mcq", "analysis"} <= set(result.llm_usage["openai"]["tasks"])
    assert "বিকল্প মডেল" not in "\n".join(tg.sent)
    single = Pipeline(settings, sources, StateStore(settings.state_path), build_client(settings, MockProvider(), sleep=no_sleep),
                      offline_article_fetcher(settings, SAMPLE_DIR / "articles"))
    assert pipe._check_provider() == "gemini" and single._check_provider() == ""


def test_check_provider_setting_is_validated(tmp_path):
    cfg = tmp_path / "config"
    shutil.copytree(load_settings(env={}).config_dir, cfg)
    text = (cfg / "settings.toml").read_text(encoding="utf-8")
    assert 'check_provider = "gemini"' in text
    (cfg / "settings.toml").write_text(text.replace('check_provider = "gemini"', 'check_provider = "paidthing"'), encoding="utf-8")
    with pytest.raises(ConfigError):
        load_settings(config_dir=cfg, env={})
    (cfg / "settings.toml").write_text(text.replace('check_provider = "gemini"', 'check_provider = ""'), encoding="utf-8")
    assert load_settings(config_dir=cfg, env={}).llm.check_provider == ""


def test_one_copied_text_does_not_set_the_count_for_the_whole_reply():
    """Only q1 copies its option's text, one past its index; the others
    paraphrase and count from 0 (a 0 among them). Read from 1, q2's 0 was
    option -1 and every agreeing key was dropped (review of 12-03)."""
    keys = [{"answer_index": 2, "options": OPTS[0]}, {"answer_index": 0, "options": OPTS[1]}, {"answer_index": 1, "options": OPTS[2]}]
    reply = {"answers": [_key_ok(1, 3, answer=OPTS[0][2], defensible=[2]), _key_ok(2, 0, answer="উত্তর: ১৯৭১ সাল"),
                         _key_ok(3, 1, answer="আসিয়ান জোট")]}
    assert verify_mcqs(reply, keys) == (keys, [])
    # Two copied texts one past their indices still say "counted from 1".
    from_one = {"answers": [_key_ok(i, c["answer_index"] + 1, answer=c["options"][c["answer_index"]]) for i, c in enumerate(keys, start=1)]}
    assert verify_mcqs(from_one, keys) == (keys, [])


def test_an_answer_repeated_with_another_verdict_is_a_conflict():
    doubts = {"answers": [_key_ok(1, 0), _key_ok(1, 0, defensible=[0, 1], sure=False), _key_ok(2, 3)]}
    assert verify_mcqs(doubts, KEYS[:2]) == (KEYS[1:2], ["answer-key check gave conflicting answers"])
    assert verify_mcqs({"answers": [_key_ok(1, 0), _key_ok(1, 0)]}, KEYS[:1]) == (KEYS[:1], [])
    reordered = {"answers": [_key_ok(1, 0, defensible=[0, 1]), _key_ok(1, 0, defensible=[1, 0])]}  # the same verdict
    assert verify_mcqs(reordered, KEYS[:1]) == ([], ["answer-key check: another option is defensible"])


def test_a_defensible_list_in_bengali_digits_is_read():
    """'[০, ১]' counted as unreadable, so 'sure' alone kept a key the checker
    disputed (review of 12-03)."""
    assert verify_mcqs({"answers": [_key_ok(1, 0, defensible="[০, ১]")]}, KEYS[:1]) == \
        ([], ["answer-key check: another option is defensible"])


def test_one_copied_text_still_counts_when_nothing_says_otherwise():
    """A two-question reply counted from 1: q1 copies its text, q2
    paraphrases and marks the option before its key. Read from 0, q1 was
    dropped and q2's disputed key shipped (review of the 12-03 fixes)."""
    reply = {"answers": [_key_ok(1, 1, answer=OPTS[0][0], defensible=[1]), _key_ok(2, 3, answer="১৯৭৩ সালে", defensible=[3])]}
    assert verify_mcqs(reply, KEYS[:2]) == (KEYS[:1], ["answer-key check marked another option"])


def test_a_stray_zero_or_defensible_from_zero_does_not_empty_a_reply_counted_from_one():
    """Every text copied one past its index: a stray [0] cost every question
    (read from 0), and 'defensible' counted from 0 beside answer_index from 1
    cost them all too; now only the stray one goes (review of the 12-03 fixes)."""
    stray = {"answers": [_key_ok(i, c["answer_index"] + 1, answer=c["options"][c["answer_index"]], defensible=[c["answer_index"] + 1])
                         for i, c in enumerate(KEYS, start=1)]}
    stray["answers"][2]["defensible"] = [0]
    assert verify_mcqs(stray, KEYS) == (KEYS[:2], ["answer-key check: another option is defensible"])
    mixed = {"answers": [_key_ok(i, c["answer_index"] + 1, answer=c["options"][c["answer_index"]], defensible=[c["answer_index"]])
                         for i, c in enumerate(KEYS[1:], start=1)]}
    assert verify_mcqs(mixed, KEYS[1:]) == (KEYS[1:], [])


def test_a_repeated_answer_that_only_leaves_a_field_out_is_one_answer():
    """A second copy without 'supported' made every id a conflict, and the
    whole check was dropped, disputes and all (review of the 12-03 fixes)."""
    short = {k: v for k, v in _key_ok(1, 0).items() if k != "supported"}
    assert verify_mcqs({"answers": [_key_ok(1, 0), short, _key_ok(2, 3)]}, KEYS[:2]) == (KEYS[:2], [])
    # Copies that complete each other: the stated dispute counts.
    parts = {"answers": [{"id": "q1", "answer_index": 0, "sure": True}, {"id": "q1", "answer_index": 0, "defensible": [0, 1]}]}
    assert verify_mcqs(parts, KEYS[:1]) == ([], ["answer-key check: another option is defensible"])


def test_an_index_of_4_says_counted_from_1_beside_one_copied_text():
    """Counted from 1 with one copied text (q1) and a 4 among the indices:
    read from 0 because most indices then matched our keys, so the checker's
    three disputes shipped as agreement (final review of 12-04)."""
    cands = [{"answer_index": 1, "options": o}
             for o in (*OPTS, ["পদ্মা", "মেঘনা", "যমুনা", "কর্ণফুলী"], ["১০০", "২০০", "৩০০", "৪০০"])]
    texts = [OPTS[0][1], "১৯৭১ সালে", "জাতিসংঘের", "কর্ণফুলী নদী", "১০০টি"]  # only q1's is copied
    marks = [2, 1, 1, 4, 1]  # the checker's options counted from 1: it agrees on q1 alone
    reply = {"answers": [_key_ok(i, m, answer=t, defensible=[]) for i, (m, t) in enumerate(zip(marks, texts), start=1)]}
    assert verify_mcqs(reply, cands) == (cands[:1], ["answer-key check marked another option"] * 4)


def test_a_reply_past_python_limits_is_unusable_not_a_crash():
    """A number over 4300 digits or nesting thousands deep raised ValueError or
    RecursionError, not an LLMError, and the whole quiz was lost instead of the
    rule-checked questions shipping (final review of 12-04)."""
    from app.llm.base import parse_json_text

    huge = "1" * 4301
    for text in ('{"answers": [{"id": "q1", "answer_index": ' + huge + "}]}", "[" * 20000 + "]" * 20000):
        with pytest.raises(InvalidResponseError):
            parse_json_text(text)
    for reply in ({"answers": [{"id": "q1", "answer_index": huge, "sure": True}]}, {"answers": [{"id": huge, "answer_index": 0, "sure": True}]}):
        with pytest.raises(InvalidResponseError):  # answers none of the shortlist
            verify_mcqs(reply, KEYS[:1])
    assert verify_mcqs({"answers": [_key_ok(1, 0, defensible=[huge])]}, KEYS[:1]) == (KEYS[:1], [])  # unreadable: 'sure' decides


def test_a_stem_takes_bengali_digits_throughout_a_number():
    """'১৮.1 মিলিয়ন' shipped in the weekly quiz of 12-04: stems are not
    bengalified (names such as COP31 keep their digits), so a mixed number
    stayed mixed (final review of 12-04)."""
    from app.questions import _explanation

    food = fact("f16", "সেপ্টেম্বর-ডিসেম্বর ২০২৬ লিন সিজনে ১৮.১ মিলিয়ন মানুষ তীব্র খাদ্য অনিরাপত্তার মুখে পড়তে পারে।")
    shipped = mcq("f16", "বাংলাদেশে কোন বছরের লিন সিজনে ১৮.1 মিলিয়ন মানুষ তীব্র খাদ্য অনিরাপত্তার মুখে পড়তে পারে?",
                  [f"সেপ্টেম্বর-ডিসেম্বর {y}" for y in ("২০২৬", "২০২৫", "২০২৭", "২০২৮")], 0)
    valid, reasons = check_mcqs({"questions": [shipped]}, [food])
    assert valid, reasons
    assert "১৮.১ মিলিয়ন" in valid[0]["question"] and "1" not in valid[0]["question"]
    cop = mcq("f17", "COP31 সম্মেলন কোন শহরে অনুষ্ঠিত হয়েছে?", ["আনতালিয়া", "বাকু", "বেলেম", "দুবাই"], 0)
    valid, reasons = check_mcqs({"questions": [cop]}, [fact("f17", "২০২৬ সালের COP31 সম্মেলন আনতালিয়ায় অনুষ্ঠিত হয়েছে।")])
    assert valid and "COP31" in valid[0]["question"], reasons  # a code keeps its digits
    assert _explanation({"explanation": food["fact"].replace("১৮.১", "১৮.1")}, food) == food["fact"]


def test_an_explanation_naming_another_month_does_not_borrow_the_year():
    from app.questions import _explanation

    vat = fact("f9", "৬৫টি পণ্য ও সেবায় ভ্যাট হার ১৫ শতাংশে উন্নীত করা হবে।", published="2026-12-04")
    wrong = {"explanation": "২০২৬ সালের জানুয়ারি থেকে ৬৫টি পণ্য ও সেবায় ভ্যাট হার ১৫ শতাংশে উন্নীত করা হবে।"}  # next January is 2027
    assert _explanation(wrong, vat) == vat["fact"]
    fine = {"explanation": "২০২৬ সালে ৬৫টি পণ্য ও সেবায় ভ্যাট হার ১৫ শতাংশে উন্নীত করার সিদ্ধান্ত হয়।"}
    assert _explanation(fine, vat) == fine["explanation"]


def _q(label, basis="article", figure=False):
    story_id, _, kind = label.partition(".")
    return {"fact_id": label, "_key": label, "source_event_id": story_id, "basis": basis, "_figure": figure, "label": label}


def test_spares_never_leave_a_story_out_and_the_final_pick_finds_a_full_quiz():
    """With each story's GK question listed before its news question, the
    spares took two questions from each of three stories and left the fourth
    out; and when the check then doubted one, the greedy pick shipped 2 of 3
    though 3 fitted (review of 12-03)."""
    from app.questions import _largest_pick, _shortlist

    paired = [_q("A.gk", "gk"), _q("A.news"), _q("B.gk", "gk"), _q("B.news"), _q("C.gk", "gk"), _q("C.news"), _q("D.news")]
    assert [c["label"] for c in _shortlist(paired, 3, 1, 2, 1)] == ["A.gk", "B.gk", "C.news", "D.news", "A.news", "B.news"]
    kept = [_q("A.gk", "gk"), _q("A.news"), _q("B.gk", "gk"), _q("B.news"), _q("C.gk", "gk")]  # the check doubted C.news
    chosen, _ = _largest_pick(kept, 3, 1, 2, 1)
    assert [c["label"] for c in chosen] == ["A.gk", "B.news", "C.gk"]
    assert [c["label"] for c in _largest_pick(kept[:2], 3, 1, 2, 1)[0]] == ["A.gk"]  # one story: one question


def test_a_short_one_per_story_quiz_takes_a_storys_second_question(settings):
    """Three storylines for three questions leave no slack: the check rejected
    one storyline's only question and the quiz went out a question short,
    though another story had a second question (review of the late fixes)."""
    facts = [fact("f1", NAME_FACTS[0]["fact"], eid="eA"), fact("f2", NAME_FACTS[1]["fact"], eid="eA"),
             fact("f3", NAME_FACTS[2]["fact"], eid="eB"), fact("f4", NAME_FACTS[3]["fact"], eid="eC")]

    def check(request):
        answers = []
        for i, it in enumerate(request.payload["items"], start=1):
            idx = it["options"].index(next(q["options"][0] for q in NAME_MCQS["questions"] if q["question"] == it["question"]))
            answers.append(_key_ok(i, (idx + 1) % 4 if "বিচারপতি" in it["question"] else idx))  # disputes eC's only question
        return {"answers": answers}

    out = generate_mcqs_from_pool(build_client(settings, ScriptedProvider([NAME_MCQS, check]), sleep=no_sleep), facts, 3)
    assert sorted(q["fact_id"] for q in out.questions) == ["f1", "f2", "f3"]


def test_stems_and_explanations_group_figures_as_the_options_do():
    from app.questions import _explanation

    food = fact("f8", "২০২৬ সালের বন্যায় প্রায় ২৩০,০০০ কৃষক পরিবার ক্ষতিগ্রস্ত হয়েছে।")
    assert _explanation({"explanation": ""}, food) == "২০২৬ সালের বন্যায় প্রায় ২,৩০,০০০ কৃষক পরিবার ক্ষতিগ্রস্ত হয়েছে।"
    valid, _ = check_mcqs({"questions": [mcq("f8", "২০২৬ সালের বন্যায় প্রায় ২৩০,০০০ পরিবার কোন পেশার?", ["কৃষক", "জেলে", "তাঁতি", "কামার"], 0)]},
                          [food])
    assert valid and "২,৩০,০০০" in valid[0]["question"]


def test_the_shortlist_starts_with_a_quiz_the_real_caps_allow():
    """Its first pass allowed a second figure question: C's only slot went to
    one the final caps could not use, and C's other question (on the same
    fact) could not be a spare, so 2 of 3 shipped (review of the 12-03 fixes)."""
    from app.questions import _largest_pick, _shortlist

    order = [_q("A.gk", "gk"), _q("A.fig", figure=True), _q("B.fig", figure=True), _q("C.fig", figure=True), {**_q("C.n"), "fact_id": "C.fig"}]
    shortlist = _shortlist(order, 3, 1, 2, 1)
    assert [c["label"] for c in shortlist] == ["A.gk", "B.fig", "C.n", "A.fig"]
    assert len(_largest_pick(shortlist, 3, 1, 2, 1)[0]) == 3


def test_a_second_gk_round_skipped_for_kept_calls_keeps_the_first_rounds_gk(settings, monkeypatch):
    """CallsKeptError from round 2's check escaped and the whole GK section
    went, round 1's checked items too (review of 12-03)."""
    import app.enrichment as enrichment
    from app.llm import CallsKeptError

    rounds = []

    def fake_round(client, stories, per_story, second, out, *rest):
        rounds.append(second)
        if second:
            raise CallsKeptError("static_gk_check not moved to openai: its last 2 call(s) are kept for later work")
        out.items[stories[0]["event_id"]] = [{"statement": "ন্যাটোর সদর দপ্তর বেলজিয়ামের ব্রাসেলসে অবস্থিত।"}]

    monkeypatch.setattr(enrichment, "_gk_round", fake_round)
    out = enrich_static_gk(build_client(settings, MockProvider(), sleep=no_sleep), [story("e1"), story("e2")], today=TODAY)
    assert rounds == [False, True] and list(out.items) == ["e1"] and out.rejected[-1].startswith("second round: ")
