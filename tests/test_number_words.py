"""Numbers a source writes as words: "a seven-member committee", "Six more
children die", "সাত সদস্যের কমিটি". A note may give them in digits. Until 22
December 2026 the checks took those for invented: the lead of that morning lost
its headline ("Six more children die with measles-like symptoms"), and a trial
run its headline and the first sentence of its summary."""

import pytest

from app.analysis import MAX_HEADLINE_FACT
from app.grounding import numbers_supported, verify_fact
from app.questions import check_mcqs
from app.util import extract_numbers, stated_numbers

from .test_gk_quiz_audit import fact as quiz_fact
from .test_gk_quiz_audit import mcq
from .test_mixed_words import ask
from .test_note_rules import EXPORTS, LOANS, profile, raw_note, validate  # noqa: F401 (profile is a fixture)

PANEL = (
    "The July charter proposed a five-member search committee. The draft proposes adding the deputy speakers from both chambers "
    "of parliament. The seven-member committee would then comprise the prime minister and the opposition leader."
)
MEMBERS = {"fact": "প্রস্তাবিত অনুসন্ধান কমিটির সদস্য ৭ জন।", "evidence": "The seven-member committee would then comprise the prime minister", "kind": "number", "prelims": True}


@pytest.mark.parametrize("text, numbers", [
    ("a five-member search committee, then a seven-member one", {"1", "5", "7"}),
    ("Six more children die with measles-like symptoms", {"6"}),
    ("twenty-one people, the forty-fifth president, thirty days, the Seventeenth Amendment", {"21", "45", "30", "17"}),
    ("two dozen boats, a dozen crew, three hundred homes, a hundred days", {"2", "24", "12", "3", "300", "100"}),
    ("seven thousand and two lakh, 1,250.5", {"7000", "200000", "1250.5"}),
    # Not in the middle of other words.
    ("someone, often, tension, weighted, sevenths, dozens, hundreds", set()),
    ("সাত সদস্যের কমিটি, পাঁচটি দেশ, দুজনের, ছয় মাস, দশ লাখ মানুষ", {"7", "5", "2", "6", "1000000"}),
    ("ছ\u09df মাস ও ছ\u09af\u09bc মাস", {"6"}),  # both spellings of য়
    ("প্রথমবারের মতো দ্বিতীয় মেয়াদ, ত্রয়োদশ ও সপ্তদশ সংশোধনী", {"1", "2", "13", "17"}),
    ("নয়টি দল, নয় সদস্য", {"9"}),
    ("তিনি আটক নন, একই বিশেষ কথা সত্য নয়; চারপাশে, সাতক্ষীরা, একাধিক, দুধ", set()),
    # Halves, as the paper writes them and in digits, with a place value or as a decimal.
    ("সাড়ে ৭ হাজার সৈন্য", {"7000", "7500", "7.5"}),
    ("সা\u09dcে সাত হাজার ও সা\u09a1\u09bcে তিন শতাংশ", {"7000", "7500", "7.5", "3", "3.5"}),  # both spellings of ড়
    ("দেড় লাখ, আড়াই কোটি, সাড়ে ৩০০", {"150000", "1.5", "2.5", "300", "350"}),
    # A time of day is no half, and Araihazar is a place.
    ("সকাল সাড়ে ৭টায়, দুপুর দেড়টায়, আড়াইহাজারে", {"7"}),
    ("", set()),
])
def test_the_numbers_a_source_states(text, numbers):
    assert stated_numbers(text) == numbers


def test_a_fact_may_give_in_digits_what_its_quote_has_in_words():
    assert verify_fact(MEMBERS["fact"], MEMBERS["evidence"], PANEL)
    assert not verify_fact(MEMBERS["fact"].replace("৭", "৮"), MEMBERS["evidence"], PANEL)
    # The quote has to state it, not only the text around it.
    assert not verify_fact("প্রস্তাবিত কমিটির সদস্য ৫ জন।", MEMBERS["evidence"], PANEL)


HALF = "বাজেটে সড়ক সংস্কারে সাড়ে ১২ লাখ কোটি টাকা রাখা হয়েছে"


@pytest.mark.parametrize("figure, right", [
    ("সাড়ে ১২ লাখ", True), ("১২ লাখ ৫০ হাজার", True), ("১২.৫ লাখ", True), ("১২,৫০,০০০", True),
    ("১২ লাখ", False), ("১৩ লাখ", False), ("সাড়ে ১৩ লাখ", False),
])
def test_a_half_may_change_its_form_but_not_get_lost(figure, right):
    assert verify_fact(f"সড়ক সংস্কারের বাজেট {figure} কোটি টাকা", HALF, HALF) is right


def test_a_half_of_the_notes_own_for_a_source_in_digits():
    for text, source in (
        ("প্রায় সাড়ে ৭ হাজার শান্তিরক্ষী", "about 7,500 peacekeepers"), ("সাড়ে ১২ লাখ কোটি টাকা", "Tk 12.5 lakh crore"),
        ("সাড়ে ৩ শতাংশ", "three and a half percent"), ("সকাল সাড়ে ৭টায়", "at 7:30am"),
    ):
        assert numbers_supported(text, stated_numbers(source)), text
    assert not numbers_supported("সাড়ে ৭ হাজার শান্তিরক্ষী", stated_numbers("8,500 peacekeepers"))


def test_headline_and_summary_keep_such_numbers(profile):  # noqa: F811
    headline = "তত্ত্বাবধায়ক প্রধান উপদেষ্টা বাছাইয়ে ৫ সদস্যের বদলে ৭ সদস্যের কমিটির প্রস্তাব"
    happened = "জুলাই সনদে ৫ সদস্যের অনুসন্ধান কমিটির প্রস্তাব ছিল। খসড়ায় সদস্য বেড়ে ৭ জন হয়েছে।"
    note = validate(raw_note([MEMBERS], headline_bn=headline, what_happened=happened), profile, source=PANEL)
    assert note["headline_bn"] == headline and note["what_happened"] == happened and note["key_facts"][0]["fact"] == MEMBERS["fact"]
    wrong = validate(raw_note([MEMBERS], headline_bn=headline.replace("৭", "৯"), what_happened=happened.replace("৭", "৯")), profile, source=PANEL)
    assert wrong["headline_bn"] == MEMBERS["fact"].rstrip("।") and "৯" not in wrong["what_happened"]


def test_a_wrong_headline_is_asked_for_once_more(profile):  # noqa: F811
    bad, good = "রপ্তানি বেড়ে ৫ বিলিয়ন ডলার", "রপ্তানি বেড়ে ৪ বিলিয়ন ডলার"
    note, provider = ask([raw_note([EXPORTS, LOANS], headline_bn=bad), raw_note([EXPORTS, LOANS], headline_bn=good)], profile)
    assert note["headline_bn"] == good and "unproven_headline" not in note
    first, second = provider.requests
    assert second.prompt.startswith(first.prompt) and f"does not state: {bad}\n" in second.prompt[len(first.prompt):]
    # No better the second time, or fewer facts: the first note stays, headed by a fact.
    for again in (raw_note([EXPORTS, LOANS], headline_bn=bad), raw_note([], headline_bn=good), "not json"):
        note, _ = ask([raw_note([EXPORTS, LOANS], headline_bn=bad), again], profile)
        assert note["headline_bn"] == EXPORTS["fact"].rstrip("। ") and "unproven_headline" not in note


def test_a_long_fact_makes_no_headline_while_there_is_a_shorter_one(profile):  # noqa: F811
    long = {**EXPORTS, "fact": f"{EXPORTS['fact'].rstrip('। ')}, যা দেশের অর্থনীতির জন্য গুরুত্বপূর্ণ, কারণ এই আয় থেকে আমদানির ব্যয় মেটানো হয় এবং রিজার্ভ বাড়ে, আর তাতে টাকার মান স্থির থাকে"}
    assert len(long["fact"]) > MAX_HEADLINE_FACT
    bad = "রপ্তানি বেড়ে ৫ বিলিয়ন ডলার"
    assert validate(raw_note([long, LOANS], headline_bn=bad), profile)["headline_bn"] == LOANS["fact"].rstrip("। ")
    assert validate(raw_note([long], headline_bn=bad), profile)["headline_bn"].startswith(EXPORTS["fact"].rstrip("। "))


def test_the_quiz_may_ask_for_a_number_the_fact_has_in_words():
    source = quiz_fact("f1", "আসিয়ানের বর্তমান সদস্যসংখ্যা এগারো।")
    assert not extract_numbers(source["fact"])
    unproven = "correct answer contains numbers not in the supporting fact"
    for right, wrong in ((1, False), (0, True)):
        question = mcq("f1", "আসিয়ানের বর্তমান সদস্যসংখ্যা কত?", ["১০", "১১", "১২", "৯"], right)
        assert (check_mcqs({"questions": [question]}, [source])[1] == [unproven]) == wrong
