"""Paths the rest of the suite never ran (final review of 12-03): the weekly
quiz in Telegram and the PDF, follow-up facts in the analysis prompt, the
answer-key and audit rejection branches, and spare questions for the check."""

import json
from datetime import date

from app.enrichment import audit_gk
from app.llm.mock import ScriptedProvider
from app.questions import verify_mcqs
from app.render import render_pdf_html
from app.revision import render_weekly

from tests.conftest import NOW, FakeTelegram


def test_followup_glue_sends_the_earlier_facts(make_pipeline, settings):
    make_pipeline(telegram=FakeTelegram()).run(now=NOW)
    state = json.loads(settings.state_path.read_text())
    earlier = next(e for e in state["events"].values() if e["status"] == "included")
    facts = [f["fact"] for f in earlier["analysis"]["key_facts"]]
    follow = json.loads(json.dumps(earlier))
    follow.update(event_id="ev_follow", status="selected", included_in=None, attempts=0)
    follow.pop("analysis", None)
    follow["screening"] = {**(earlier.get("screening") or {}), "development_kind": "decision", "new_development": "নতুন সিদ্ধান্ত",
                           "followup_of": {"event_id": earlier["event_id"], "date": "2026-10-23", "headline": "আগের খবর"}}
    state["events"]["ev_follow"] = follow
    settings.state_path.write_text(json.dumps(state))
    seen = []

    def analysis(request):
        seen.append(request)
        return {"relevant": False, "rejection_reason": "probe"}

    pipe = make_pipeline(provider=ScriptedProvider([analysis]), telegram=FakeTelegram())
    pipe.state = pipe.store.load()
    pipe._pending_analysis = lambda now, topup=False: [pipe.state["events"]["ev_follow"]]
    pipe._analyse(NOW)
    assert len(seen) == 1
    prompt = seen[0].prompt
    assert "facts_already_sent" in prompt and all(f in prompt for f in facts), prompt[-800:]


def test_answer_key_rejection_branches():
    c = {"question": "q", "options": ["a", "b", "c", "d"], "answer_index": 0}
    kept, reasons = verify_mcqs({"answers": [
        {"id": "q1", "answer_index": 1, "defensible": [1], "supported": True, "sure": True},
        {"id": "q2", "answer_index": 0, "defensible": [0], "supported": False, "sure": True},
        {"id": "q3", "answer_index": 0, "defensible": [0], "supported": True, "sure": "yes"},
    ]}, [c, dict(c), dict(c)])
    assert kept == [] and reasons == ["answer-key check marked another option", "answer-key check: unsupported or unsure",
                                      "answer-key check: unsupported or unsure"]


def test_audit_rejection_branches():
    items = [{"sentence": "x"}, {"sentence": "y"}]
    kept, reasons = audit_gk({"items": [{"id": "a1", "verdict": "false"}, {"id": "a2", "verdict": "true", "static": False}]}, items)
    assert kept == [] and reasons == ["audit: sentence not judged true", "audit: not static"]


def test_weekly_mcq_explanation_lines():
    q = {"question": "প্রশ্ন?", "options": ["ক", "খ", "গ", "ঘ"], "answer_index": 2, "explanation": "ব্যাখ্যা <b>",
         "source": "Example", "url": "https://example.com/a", "basis": "article"}
    entries = [("2026-12-01", {"h": "শিরোনাম", "f": ["তথ্য"]})]
    sections = render_weekly(entries, date(2026, 11, 28), date(2026, 12, 4), [q], {})
    text = "\n".join(sections)
    assert "💡 <tg-spoiler>" in text and "ব্যাখ্যা &lt;b&gt;" in text, text
    weekly = {"from": "2026-11-28", "to": "2026-12-04", "entries": [list(e) for e in entries], "mcqs": [q]}
    html = render_pdf_html(date(2026, 12, 4), [], [], [], [], weekly=weekly)
    assert "💡 ব্যাখ্যা &lt;b&gt;" in html


def test_a_story_s_gk_question_does_not_crowd_out_its_news_question(settings):
    """Three stories, each with a GK and a news question, the GK ones listed
    first: the check's shortlist keeps spares from the same stories, so the
    GK limit (two) still leaves room for the third story's news question."""
    from app.llm import build_client
    from app.questions import generate_mcqs_from_pool

    from tests.test_gk_quiz_audit import fact, mcq, no_sleep

    gk = [("জাতিসংঘ ১৯৪৫ সালে প্রতিষ্ঠিত হয়।", "জাতিসংঘ কোন সালে প্রতিষ্ঠিত হয়?", "১৯৪৫", "1945"),
          ("বিশ্ব বাণিজ্য সংস্থা ১৯৯৫ সালে প্রতিষ্ঠিত হয়।", "বিশ্ব বাণিজ্য সংস্থা কোন সালে প্রতিষ্ঠিত হয়?", "১৯৯৫", "1995"),
          ("সার্ক ১৯৮৫ সালে প্রতিষ্ঠিত হয়।", "সার্ক কোন সালে প্রতিষ্ঠিত হয়?", "১৯৮৫", "1985")]
    news = [("বাংলাদেশ ব্যাংকের গভর্নর আহসান এইচ মনসুর", "বাংলাদেশ ব্যাংকের গভর্নর কে?",
             ["আহসান এইচ মনসুর", "আবদুর রউফ তালুকদার", "ফজলে কবির", "আতিউর রহমান"]),
            ("কপ৩১ সম্মেলন তুরস্কের আন্তালিয়ায় অনুষ্ঠিত হয়", "কপ৩১ সম্মেলন কোন দেশে অনুষ্ঠিত হয়?", ["তুরস্ক", "ব্রাজিল", "আজারবাইজান", "মিসর"]),
            ("আইসিসির প্রধান কৌঁসুলি করিম খান", "আইসিসির প্রধান কৌঁসুলি কে?", ["করিম খান", "ফাতু বেনসুদা", "লুইস মোরেনো ওকাম্পো", "সার্জ ব্রামার্টজ"])]
    facts, questions, answers = [], [], {}
    for i, ((statement, q, bn, en), (text, nq, options)) in enumerate(zip(gk, news), start=1):
        eid, headline = f"e{i}", f"খবর {i}"
        facts += [fact(f"g{i}", statement, basis="gk", eid=eid, story_h=headline, evidence=statement, gk_question=q, gk_answers=[bn, en]),
                  fact(f"n{i}", text, eid=eid, story_h=headline)]
        year = int(en)
        questions.append(mcq(f"g{i}", q, [bn] + [str(year + d).translate(str.maketrans("0123456789", "০১২৩৪৫৬৭৮৯")) for d in (-10, 10, 20)], 0))
        answers[q] = bn
    for i, (_text, nq, options) in enumerate(news, start=1):
        questions.append(mcq(f"n{i}", nq, options, 0))
        answers[nq] = options[0]

    def check(request):
        items = request.payload["items"]
        return {"answers": [{"id": it["id"], "answer_index": it["options"].index(answers[it["question"]]),
                             "defensible": [it["options"].index(answers[it["question"]])], "supported": True, "sure": True}
                            for it in items]}

    prov = ScriptedProvider([{"questions": questions}, check])
    out = generate_mcqs_from_pool(build_client(settings, prov, sleep=no_sleep), facts, 3)
    assert len(prov.requests[1].payload["items"]) == 6  # two per story
    assert sorted(q["fact_id"] for q in out.questions) == ["g1", "g2", "n3"]
