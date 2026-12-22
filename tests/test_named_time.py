"""Relative years and months in a note are named by the engine itself: "this
fiscal year" and "last year" stood in one note in five of the first month."""

import unicodedata

import pytest

from app.analysis import standalone, validate_analysis
from app.named_time import name_time
from app.questions import quizzable
from app.syllabus import load_syllabus

DECEMBER = "2026-12-15T04:00:00+00:00"
JANUARY = "2027-01-10T04:00:00+00:00"
JULY_2027 = "2027-07-02T04:00:00+00:00"


@pytest.mark.parametrize("text, published, expected", [
    # the fiscal year
    ("চলতি অর্থবছরের প্রথম চার মাসে এডিপির ৬.৫৩ শতাংশ বাস্তবায়িত", DECEMBER, "২০২৬-২৭ অর্থবছরের প্রথম চার মাসে এডিপির ৬.৫৩ শতাংশ বাস্তবায়িত"),
    ("গত অর্থবছরের একই সময়ের চেয়ে ১৩৭ কোটি ডলার বেশি", DECEMBER, "২০২৫-২৬ অর্থবছরের একই সময়ের চেয়ে ১৩৭ কোটি ডলার বেশি"),
    ("আগামী অর্থবছরেও ভর্তুকি থাকবে", DECEMBER, "২০২৭-২৮ অর্থবছরেও ভর্তুকি থাকবে"),
    ("চলতি অর্থবছরে রপ্তানি বেড়েছে", JANUARY, "২০২৬-২৭ অর্থবছরে রপ্তানি বেড়েছে"),
    ("চলতি অর্থবছরে রপ্তানি বেড়েছে", JULY_2027, "২০২৭-২৮ অর্থবছরে রপ্তানি বেড়েছে"),
    # the calendar year
    ("হামে এ বছর ১,৪২২ জনের মৃত্যু", DECEMBER, "হামে ২০২৬ সালে ১,৪২২ জনের মৃত্যু"),
    ("চলতি বছরের সেপ্টেম্বর শেষে খেলাপি ঋণ", DECEMBER, "২০২৬ সালের সেপ্টেম্বর শেষে খেলাপি ঋণ"),
    ("গত বছর অক্টোবরে বিরতি শুরু হয়", DECEMBER, "২০২৫ সালের অক্টোবরে বিরতি শুরু হয়"),
    ("গত বছরের তুলনায় এ বছর কর্মী বেশি", JANUARY, "২০২৬ সালের তুলনায় ২০২৭ সালে কর্মী বেশি"),
    ("গত বছর থেকে মেলা বন্ধ", DECEMBER, "২০২৫ সাল থেকে মেলা বন্ধ"),
    ("আগামী বছরেই ভোট", DECEMBER, "২০২৭ সালেই ভোট"),
    ("এ বছর ইতিহাসের উষ্ণতম বছর হতে যাচ্ছে", DECEMBER, "২০২৬ সাল ইতিহাসের উষ্ণতম বছর হতে যাচ্ছে"),
    # months
    ("গত মাসে রায় দিয়েছে আইসিজে", DECEMBER, "২০২৬ সালের নভেম্বর মাসে রায় দিয়েছে আইসিজে"),
    ("গত মাসের মূল্যস্ফীতি", JANUARY, "২০২৬ সালের ডিসেম্বর মাসের মূল্যস্ফীতি"),
    ("চলতি মাসেই চূড়ান্ত হতে পারে", DECEMBER, "২০২৬ সালের ডিসেম্বর মাসেই চূড়ান্ত হতে পারে"),
    ("গত সেপ্টেম্বর শেষে ঘাটতি ছিল", DECEMBER, "২০২৬ সালের সেপ্টেম্বর শেষে ঘাটতি ছিল"),
    ("গত নভেম্বরে চালু হয়", JANUARY, "২০২৬ সালের নভেম্বরে চালু হয়"),
    ("গত ১৭ই নভেম্বর অনুমোদন", DECEMBER, "২০২৬ সালের ১৭ই নভেম্বর অনুমোদন"),
    ("গত ৩০ জুলাই শহীদ মিনারে ঘোষণা", DECEMBER, "২০২৬ সালের ৩০ জুলাই শহীদ মিনারে ঘোষণা"),
    ("গত ২০ ডিসেম্বর চালু", DECEMBER, "২০২৫ সালের ২০ ডিসেম্বর চালু"),
    ("আগামী ২০ ডিসেম্বর চালু", DECEMBER, "২০২৬ সালের ২০ ডিসেম্বর চালু"),
    ("আগামী ৫ জানুয়ারির মধ্যে মতামত", DECEMBER, "২০২৭ সালের ৫ জানুয়ারির মধ্যে মতামত"),
    ("আগামী মে মাসে নির্বাচন", DECEMBER, "২০২৭ সালের মে মাসে নির্বাচন"),
])
def test_the_year_and_the_month_are_named(text, published, expected):
    named = name_time(text, published, home=True)
    assert named == unicodedata.normalize("NFC", expected)
    assert name_time(named, published, home=True) == named, "a second time changes nothing"


@pytest.mark.parametrize("text", [
    "গত ২৫ বছরে বিশ্বের বন কমেছে", "গত দুই বছরে দাম বেড়েছে", "আগামী পাঁচ বছরের পরিকল্পনা", "আগামী বছরগুলোতে চাপ বাড়বে",  # spans
    "আগামী ২০২৭-২৮ অর্থবছর ৯ মাসের হবে", "আগামী ৪ জানুয়ারি ২০২৭ শুনানি", "চলতি অর্থবছরের (২০২৬-২৭) বাজেট",  # named already
    "চলতি বছর (২০২৬) শেষ হচ্ছে", "গত মাসে (নভেম্বর) রপ্তানি কমেছে",
    "গত ডিসেম্বরে বন্ধ হয়", "আগামী ডিসেম্বরে চালু হবে",  # in December: which one?
    "আগের বছরের চেয়ে বেশি", "আগের অর্থবছরে ছিল ১৮ শতাংশ",  # counted from the year the note speaks of
    "২০২৫ সালে মৃত্যু গত বছরের চেয়ে কম", "এ বছর ঋণের সুদ ১,৫০,০০০ কোটি টাকা ছাড়াতে পারে", "রাজস্ব আদায় গত বছরের চেয়ে কম",
    "গত জুলাই গণঅভ্যুত্থানের পর", "আগামী জুলাই সনদ বাস্তবায়ন", "চলতি লং মার্চ", "গত ২৪ ঘণ্টায় ৬ জন", "গত সপ্তাহে শুরু", "এ ডিসেম্বরে শীত বেশি",
])
def test_what_is_not_certain_stays_as_it_is(text):
    assert name_time(text, DECEMBER, home=True) is text


def test_only_bangladeshs_own_fiscal_year_is_named():
    text = "চলতি অর্থবছরে প্রবৃদ্ধি ৬ শতাংশ"
    assert name_time(text, DECEMBER) == text
    assert name_time("বাংলাদেশে " + text, DECEMBER).endswith("২০২৬-২৭ অর্থবছরে প্রবৃদ্ধি ৬ শতাংশ")
    assert name_time("ভারতে " + text, DECEMBER, home=True) == "ভারতে " + text, "it begins in April there"


@pytest.mark.parametrize("published", [None, "", "not a date"])
def test_without_a_date_nothing_is_counted(published):
    assert name_time("গত বছর বন্যা হয়", published, home=True) == "গত বছর বন্যা হয়"
    assert name_time("", DECEMBER) == ""


def test_the_day_is_bangladeshs():
    late = "2026-12-31T19:00:00+00:00"  # 1 January, one o'clock in Dhaka
    assert name_time("গত বছর বন্যা হয়", late) == unicodedata.normalize("NFC", "২০২৬ সালে বন্যা হয়")


@pytest.mark.parametrize("ya", ["\u09df", "\u09af\u09bc"])  # য় is written in two ways
def test_both_ways_of_writing_a_letter(ya):
    assert name_time(f"আগামী ২১ জানু{ya}ারি ভোট", DECEMBER) == unicodedata.normalize("NFC", "২০২৭ সালের ২১ জানুয়ারি ভোট")


def test_a_whole_note(settings):
    source = (
        "The government spent 6.53 percent of the development budget in the first four months of the current fiscal year. "
        "Last year the rate was 7.90 percent. The revised programme will be ready by January 5, the planning adviser said."
    )
    facts = [
        {"fact": "চলতি অর্থবছরের প্রথম চার মাসে উন্নয়ন কর্মসূচির ৬.৫৩ শতাংশ বাস্তবায়িত হয়েছে", "kind": "number", "prelims": True,
         "evidence": "spent 6.53 percent of the development budget in the first four months of the current fiscal year"},
    ]
    raw = {
        "relevant": True, "evidence_sufficient": True, "headline_bn": "চলতি অর্থবছরে উন্নয়ন কর্মসূচির ৬.৫৩ শতাংশ বাস্তবায়ন",
        "syllabus_topic": "bd_budget_fiscal", "categories": ["economy"], "likely_question": "",
        "what_happened": "চলতি অর্থবছরের প্রথম চার মাসে বাস্তবায়ন ৬.৫৩ শতাংশ।", "why_it_matters": "বাজেট বাস্তবায়নের সক্ষমতা।", "key_facts": facts,
        "attributed_claims": [{"claim": "সংশোধিত কর্মসূচি আগামী ৫ জানুয়ারির মধ্যে তৈরি হবে", "attributed_to": "পরিকল্পনা উপদেষ্টা",
                               "evidence": "The revised programme will be ready by January 5"}],
        "written_points": ["চলতি অর্থবছরে বাস্তবায়নের ধীরগতি প্রবৃদ্ধি কমাতে পারে।"], "whats_new": "", "background_context": "", "institutions": [],
        "scores": {"syllabus_relevance": 9, "significance": 8, "factual_density": 8, "written_potential": 8, "novelty": 8},
    }
    weights = {"syllabus_relevance": 0.30, "significance": 0.25, "factual_density": 0.20, "written_potential": 0.15, "novelty": 0.10}
    note = validate_analysis(raw, source, "ADP spending slows", DECEMBER, weights, load_syllabus(settings.config_dir), 7)
    [fact] = note["key_facts"]
    assert fact["fact"].startswith("২০২৬-২৭ অর্থবছরের প্রথম চার মাসে") and fact["prelims"]
    assert fact["evidence"] == facts[0]["evidence"], "the quote stays the paper's"
    assert standalone(fact["fact"]) and quizzable(fact["fact"], DECEMBER)
    assert note["headline_bn"].startswith("২০২৬-২৭ অর্থবছরে")
    assert note["what_happened"].startswith("২০২৬-২৭ অর্থবছরের")
    assert note["written_points"][0].startswith("২০২৬-২৭ অর্থবছরে")
    assert unicodedata.normalize("NFC", "২০২৭ সালের ৫ জানুয়ারির মধ্যে") in note["attributed_claims"][0]["claim"]
