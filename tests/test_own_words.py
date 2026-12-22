"""Facts from a Bengali paper in the note's own words: the prompt asks for
another sentence than the paper's. A fact that is truly retold has to pass
every check; one that stays close to its quote is counted, and named where the
model is asked a second time anyway, but never dropped. The quotes in this file
are made up, no paper wrote them."""

import json
import logging
import re

import pytest

from app.analysis import standalone
from app.grounding import close_to_quote, verify_fact
from app.llm.mock import MockProvider
from app.prompts import ANALYSIS_SYSTEM

from .conftest import NOW, FakeTelegram
from .test_mixed_words import ask
from .test_note_rules import EXPORTS, LOANS, PHARMA, fact, profile, raw_note, validate  # noqa: F401 (profile is a fixture)

RETOLD = [  # the paper's sentence, and the fact a note makes of it
    ("২০২৫–২৬ অর্থবছরে চা রপ্তানি আগের অর্থবছরের তুলনায় ১২ দশমিক ৫ শতাংশ বেড়ে ২৪ লাখ ৫০ হাজার কেজিতে দাঁড়িয়েছে বলে চা বোর্ডের প্রতিবেদনে উল্লেখ করা হয়েছে।",
     "চা বোর্ডের হিসাবে ২৪ লাখ ৫০ হাজার কেজি চা রপ্তানি হয়েছে ২০২৫-২৬ অর্থবছরে, আগের অর্থবছরের চেয়ে ১২.৫ শতাংশ বেশি।"),
    ("প্রস্তাবিত খাল সুরক্ষা আইনে খাল দখলের সর্বোচ্চ শাস্তি হিসেবে তিন বছরের কারাদণ্ড বা পাঁচ লাখ টাকা অর্থদণ্ড অথবা উভয় দণ্ডের বিধান রাখা হয়েছে।",
     "প্রস্তাবিত খাল সুরক্ষা আইনে খাল দখলের সাজা সর্বোচ্চ ৩ বছরের কারাদণ্ড, ৫ লাখ টাকা অর্থদণ্ড বা দুটিই।"),
    ("নীলডাঙ্গা সেতুর নির্মাণকাজ ২০২৩ সালের মার্চে শুরু হয়ে ২০২৭ সালের জুনে শেষ হওয়ার কথা রয়েছে, যার দৈর্ঘ্য ১ দশমিক ৮ কিলোমিটার।",
     "১.৮ কিলোমিটার লম্বা নীলডাঙ্গা সেতুর কাজ চলছে ২০২৩ সালের মার্চ থেকে, শেষ হওয়ার কথা ২০২৭ সালের জুনে।"),
    ("সরকারি হাসপাতালগুলোতে চিকিৎসকের প্রায় সাড়ে ৪ হাজার পদ দীর্ঘদিন ধরে শূন্য রয়েছে বলে সংসদীয় কমিটির বৈঠকে জানানো হয়।",
     "চিকিৎসকের প্রায় ৪ হাজার ৫০০ পদ খালি সরকারি হাসপাতালে (সংসদীয় কমিটির তথ্য)।"),
    ("জরিপ অনুযায়ী, দেশের ৩৮ শতাংশ পরিবার নিরাপদ পানির জন্য গভীর নলকূপের ওপর নির্ভরশীল, ২০১৯ সালে এই হার ছিল ৩১ শতাংশ।",
     "নিরাপদ পানি পেতে গভীর নলকূপই ভরসা দেশের ৩৮ শতাংশ পরিবারের; ২০১৯ সালে ছিল ৩১ শতাংশের (জরিপের হিসাব)।"),
    ("দুই দেশের মধ্যে স্বাক্ষরিত চুক্তির আওতায় পাঁচ বছরে বাংলাদেশের দেড় হাজার নার্সকে জাপানে প্রশিক্ষণ দেওয়া হবে।",
     "জাপান ৫ বছরে প্রশিক্ষণ দেবে বাংলাদেশের ১,৫০০ নার্সকে; এ নিয়ে দুই দেশ চুক্তি সই করেছে।"),
    ("নির্বাচন কমিশন ২৮ নভেম্বর প্রজ্ঞাপন জারি করে ভোটার তালিকা হালনাগাদের সময়সীমা ৩১ জানুয়ারি পর্যন্ত বাড়িয়েছে।",
     "ভোটার তালিকা হালনাগাদ করা যাবে ৩১ জানুয়ারি পর্যন্ত; সময় বাড়ানোর প্রজ্ঞাপন নির্বাচন কমিশন দেয় ২৮ নভেম্বর।"),
    ("বিশ্বের সবচেয়ে বেশি আম উৎপাদনকারী দেশের তালিকায় বাংলাদেশের অবস্থান সপ্তম, আর তালিকার শীর্ষে রয়েছে ভারত।",
     "আম উৎপাদনে বিশ্বে প্রথম ভারত, বাংলাদেশ ৭ম।"),
    ("প্রাথমিক বিদ্যালয়ে সহকারী শিক্ষকের ১৪,৩৮৫টি শূন্য পদের বিপরীতে এবার আবেদন করেছেন ১০ লাখ ৮০ হাজার চাকরিপ্রার্থী।",
     "সহকারী শিক্ষক হতে প্রাথমিকে আবেদন পড়েছে ১০ লাখ ৮০ হাজার, পদ ১৪ হাজার ৩৮৫টি।"),
]
ARTICLE = " ".join(quote for quote, _ in RETOLD)


@pytest.mark.parametrize("quote, retold", RETOLD)
def test_a_retold_fact_passes_every_check(profile, quote, retold):  # noqa: F811
    note = validate(raw_note([fact(retold, quote)]), profile, source=ARTICLE)
    assert [f["fact"] for f in note["key_facts"]] == [retold]
    assert not close_to_quote(retold, quote) and close_to_quote(quote, quote)


def test_the_prompts_own_example_is_what_it_asks_for():
    (quote, retold), = re.findall(r'evidence "([^"]+)"\n +fact "([^"]+)"', ANALYSIS_SYSTEM)
    assert verify_fact(retold, quote, quote) and standalone(retold)
    assert not close_to_quote(retold, quote) and close_to_quote(quote, quote)


@pytest.mark.parametrize("text, quote, names, close", [
    # Eight words in a row, whatever stands around them.
    ("গত সপ্তাহে নদীর পানি বেড়ে তীরের অনেক গ্রাম ডুবে গেছে", "ভারী বৃষ্টিতে নদীর পানি বেড়ে তীরের অনেক গ্রাম ডুবে গেছে বলে জানা যায়", [], True),
    ("নদীর পানি বেড়ে তীরের বহু গ্রাম ডুবে গেছে", "নদীর পানি বেড়ে তীরের অনেক গ্রাম ডুবে গেছে", [], False),
    # Figures, written either way, and names neither count nor end the row ...
    ("জেলায় ধান হয়েছে ১২ লাখ ৩০ হাজার টন", "জেলায় ধান হয়েছে ১২,৩০,০০০ টন", [], False),
    ("গত বছর জেলায় ৫ লাখ টন ধান ও ২ লাখ টন গম হয়েছে", "গত বছর জেলায় ৫ লাখ টন ধান ও ২ লাখ টন গম হয়েছে", [], True),
    ("চুক্তিতে সই করেছে বাংলাদেশ পানি উন্নয়ন বোর্ড ও বিশ্বব্যাংক", "চুক্তিতে সই করেছে বাংলাদেশ পানি উন্নয়ন বোর্ড ও বিশ্বব্যাংক", [], True),
    ("চুক্তিতে সই করেছে বাংলাদেশ পানি উন্নয়ন বোর্ড ও বিশ্বব্যাংক", "চুক্তিতে সই করেছে বাংলাদেশ পানি উন্নয়ন বোর্ড ও বিশ্বব্যাংক",
     ["বাংলাদেশ পানি উন্নয়ন বোর্ড", "বিশ্বব্যাংক"], False),
    # ... and an English title in a Bengali sentence is no copied one.
    ("প্রকল্পের নাম হবে Social Protection through Information and Communication Technology Project",
     "The project will be called Social Protection through Information and Communication Technology Project", [], False),
    ("", "", [], False),
])
def test_what_counts_as_the_papers_own_sentence(text, quote, names, close):
    assert close_to_quote(text, quote, names) is close


COPIED = [fact(quote, quote) for quote, _ in RETOLD[:2]]
OWN = [fact(retold, quote) for quote, retold in RETOLD[:2]]
ENGLISH_LEFT = {"what_happened": "চা রপ্তানি exportsের হিসাবে ১২.৫ শতাংশ বেড়েছে।"}
GOOD = "চা রপ্তানি ১২.৫ শতাংশ বেড়েছে।"


def test_the_papers_words_alone_are_no_reason_to_ask_again(profile):  # noqa: F811
    note, provider = ask([raw_note(COPIED, headline_bn="", what_happened=GOOD)], profile, source=ARTICLE)
    assert len(provider.requests) == 1 and [f["fact"] for f in note["key_facts"]] == [f["fact"] for f in COPIED]


def test_a_second_try_is_told_which_facts_to_retell(profile):  # noqa: F811
    first = raw_note([COPIED[0], OWN[1]], headline_bn="", **ENGLISH_LEFT)
    note, provider = ask([first, raw_note(OWN, headline_bn="", what_happened=GOOD)], profile, source=ARTICLE)
    asked = provider.requests[1].prompt[len(provider.requests[0].prompt):]
    assert "exportsের" in asked and COPIED[0]["fact"] in asked and OWN[1]["fact"] not in asked
    assert note["what_happened"] == GOOD and [f["fact"] for f in note["key_facts"]] == [f["fact"] for f in OWN]
    # Nothing about it where every fact is the note's own.
    _, provider = ask([raw_note(OWN, headline_bn="", **ENGLISH_LEFT), "not json"], profile, source=ARTICLE)
    assert "own words" not in provider.requests[1].prompt[len(provider.requests[0].prompt):]


def test_no_fact_is_lost_for_its_wording(profile):  # noqa: F811
    note, _ = ask([raw_note(COPIED, headline_bn="", **ENGLISH_LEFT), raw_note(OWN[:1], headline_bn="", what_happened=GOOD)], profile, source=ARTICLE)
    assert [f["fact"] for f in note["key_facts"]] == [f["fact"] for f in COPIED]
    # Without that request one fact fewer is still a fair price for a summary in Bengali.
    left = raw_note([EXPORTS, LOANS, PHARMA], what_happened="বাংলাদেশের পণ্য exportsের পরিমাণ ৪ বিলিয়ন ডলার।")
    assert len(ask([left, raw_note([EXPORTS, LOANS])], profile)[0]["key_facts"]) == 2


class RetellsOne(MockProvider):
    """The stand-in model copies its facts; here it retells one of three."""

    def _analysis(self, payload):
        note = super()._analysis(payload)
        for f in note["key_facts"]:
            if "১৯টি জেলায়" in f["evidence"]:
                f["fact"] = "ঘূর্ণিঝড়ের জন্য তৈরি আছে ৪,২০০ আশ্রয়কেন্দ্র, উপকূলের ১৯ জেলায়।"
        return note


def last_run(settings):
    return json.loads(settings.state_path.read_text(encoding="utf-8"))["runs"][-1]


def test_an_edition_counts_the_facts_in_the_papers_words(make_pipeline, settings, caplog):
    caplog.set_level(logging.INFO)
    result = make_pipeline(provider=RetellsOne(), telegram=FakeTelegram()).run(now=NOW)
    assert result.outcome == "delivered" and result.stories == 3
    # One of the three stories is from a Bengali paper.
    assert (last_run(settings)["close_facts"], last_run(settings)["bengali_facts"]) == (2, 3)
    assert "2 of 3 facts from Bengali papers are close to the paper's wording" in caplog.text


def test_no_edition_fails_for_that_count(make_pipeline, settings, monkeypatch):
    def broken(note):
        raise RuntimeError("simulated")

    monkeypatch.setattr("app.pipeline.close_facts", broken)
    result = make_pipeline(telegram=FakeTelegram()).run(now=NOW)
    assert result.outcome == "delivered" and result.stories == 3 and last_run(settings)["errors"] == []
