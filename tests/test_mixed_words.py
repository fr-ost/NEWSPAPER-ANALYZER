"""Words that come out half Bengali, half English ("বাজেটary", "ভুulnerable"):
a note with one is asked for once more; a quiz question or a background fact
with one is left out."""

import pytest

from app.analysis import KEEP_CALLS, AnalysisInput, analyse
from app.enrichment import validate_gk
from app.grounding import mixed_words
from app.llm import LLMClient, QuotaExhaustedError
from app.llm.mock import ScriptedProvider
from app.questions import _explanation, check_mcqs

from .conftest import no_sleep
from .test_gk_quiz_audit import fact as quiz_fact
from .test_gk_quiz_audit import mcq
from .test_note_rules import EXPORTS, LOANS, PUBLISHED, SOURCE, WEIGHTS, profile, raw_note  # noqa: F401 (profile is a fixture)
from .test_quality_rules import gk, story


@pytest.mark.parametrize("text, count", [
    ("সরকারের বাজেটary ব্যয়", 1),
    ("জলবায়ু-ভুulnerable দেশ", 1),
    ("probeটি থ্রাস্টার চালিয়ে probeটির কক্ষপথ", 2),
    ("IMF-এর ঋণ, UNDPর প্রতিবেদন, COP31এ, iPhoneএর দাম, NASAর মিশন", 0),
    ("খাদ্যনিরাপত্তা শ্রেণিবিন্যাস (IPC), mRNA টিকা, H5N1", 0),
    ("২C ও £৫m", 0),  # figures with a unit: util.bengalify writes those out
    ("", 0),
])
def test_what_counts_as_a_mixed_word(text, count):
    assert mixed_words(text) == count


def ask(replies, profile, max_calls=36):  # noqa: F811
    provider = ScriptedProvider(replies)
    client = LLMClient(provider, max_calls=max_calls, min_interval=0, max_retries=0, backoff_base=0, backoff_max=0, max_retry_after=0, sleep=no_sleep)
    note = analyse(client, AnalysisInput("full", SOURCE, "a1"), "Exports hit $4bn", "The Daily Star", PUBLISHED, WEIGHTS, profile, 7)
    return note, provider


GOOD = "বাংলাদেশের পণ্য রপ্তানি ৪ বিলিয়ন ডলারে পৌঁছেছে।"
MIXED = raw_note([EXPORTS, LOANS], what_happened="বাংলাদেশের পণ্য exportsের পরিমাণ ৪ বিলিয়ন ডলার।")


def test_a_note_with_a_mixed_word_is_asked_for_once_more(profile):  # noqa: F811
    note, provider = ask([MIXED, raw_note([EXPORTS, LOANS])], profile)
    assert note["what_happened"] == GOOD and note["mode"] == "full"
    first, second = provider.requests
    assert second.prompt.startswith(first.prompt) and "mix Bengali and English letters" in second.prompt[len(first.prompt):]


def test_a_clean_note_is_asked_for_once(profile):  # noqa: F811
    note, provider = ask([raw_note([EXPORTS, LOANS])], profile)
    assert note["what_happened"] == GOOD and len(provider.requests) == 1


@pytest.mark.parametrize("second", [
    raw_note([], relevant=False), raw_note([]), "not json", QuotaExhaustedError("daily"), {"relevant": True}, MIXED,
])
def test_the_first_note_stays_when_the_second_is_no_better(profile, second):  # noqa: F811
    note, _ = ask([MIXED, second, second], profile)
    assert "exportsের" in note["what_happened"] and len(note["key_facts"]) == 2


def test_no_second_try_from_the_calls_the_run_still_needs(profile):  # noqa: F811
    _, provider = ask([MIXED], profile, max_calls=KEEP_CALLS + 1)
    assert len(provider.requests) == 1


def test_a_question_or_background_fact_with_a_mixed_word_is_left_out():
    source = quiz_fact("f1", "২০২৬ সালের COP31 সম্মেলন আনতালিয়ায় অনুষ্ঠিত হয়েছে।")
    ok = mcq("f1", "COP31 সম্মেলন কোন শহরে অনুষ্ঠিত হয়েছে?", ["আনতালিয়া", "বাকু", "বেলেম", "দুবাই"], 0)
    assert check_mcqs({"questions": [ok]}, [source])[0]
    for bad in ({**ok, "question": "COP31 summitটি কোন শহরে অনুষ্ঠিত হয়েছে?"}, {**ok, "options": ["আনতালিয়া", "বাকু", "বেলেmর", "দুবাই"]}):
        valid, reasons = check_mcqs({"questions": [bad]}, [source])
        assert valid == [] and reasons == ["a word mixes Bengali and English letters"]
    # A mixed word in the explanation alone: the fact stands in for it.
    assert _explanation({"explanation": "COP31 summitটি আনতালিয়ায় হয়েছে।"}, source) == source["fact"]
    kept, reasons = validate_gk({"items": [gk(statement="তত্ত্বাবধায়ক সরকার systemটি ১৯৯৬ সালে যুক্ত হয়।")]}, {"s1": story()})
    assert kept == [] and reasons == ["a word mixes Bengali and English letters"]
