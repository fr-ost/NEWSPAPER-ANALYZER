"""Words that come out half Bengali, half English ("বাজেটary", "ভুulnerable") and
English phrases left standing in a Bengali sentence ("lean season-এ"): a note
with one is asked for once more; a quiz question or a background fact with a
half-English word is left out."""

import pytest

from app.analysis import KEEP_CALLS, AnalysisInput, analyse
from app.enrichment import validate_gk
from app.grounding import foreign_words, mixed_words
from app.llm import LLMClient, QuotaExhaustedError
from app.llm.base import FallbackClient
from app.llm.mock import MockProvider, ScriptedProvider
from app.questions import _explanation, check_mcqs

from .conftest import no_sleep
from .test_gk_quiz_audit import fact as quiz_fact
from .test_gk_quiz_audit import mcq
from .test_note_rules import EXPORTS, LOANS, PHARMA, PUBLISHED, SOURCE, WEIGHTS, profile, raw_note  # noqa: F401 (profile is a fixture)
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


@pytest.mark.parametrize("text, words", [
    # As they stood in the editions of 11-23, 12-08 and 12-11.
    ("এপ্রিল-জুলাইয়ের lean season-এ ৭৮ লাখ মানুষ acute food insecurity-র মুখে পড়বে।", ["lean season", "acute food insecurity"]),
    ("মেটার ২,০০০-এর বেশি cache servers আছে, ক্ষমতা ২৫ terabits per second-এর বেশি।", ["cache servers", "terabits per second"]),
    ("সংঘাত, displacement, dry spells ও 'forced labour' উদ্বেগ", ["displacement", "dry spells", "forced labour"]),
    ("বাজেটary ব্যয় ও probeটি", ["বাজেটary", "probeটি"]),
    # Names, titles, abbreviations, terms in brackets, addresses, short units.
    ("Board of Peace, iPhone, Industry 100 ও Bangladesh Bureau of Statistics-এর হিসাব", []),
    ("সমঝোতা স্মারক (memorandum of understanding) ও mRNA টিকা [messenger RNA]", []),
    ("news.un.org ও bbs.gov.bd ঠিকানায়, ৫ kg", []),
    ("", []),
])
def test_what_counts_as_english_left_standing(text, words):
    assert foreign_words(text) == words


def ask(replies, profile, max_calls=36, source=SOURCE):  # noqa: F811
    provider = ScriptedProvider(replies)
    client = LLMClient(provider, max_calls=max_calls, min_interval=0, max_retries=0, backoff_base=0, backoff_max=0, max_retry_after=0, sleep=no_sleep)
    note = analyse(client, AnalysisInput("full", source, "a1"), "Exports hit $4bn", "The Daily Star", PUBLISHED, WEIGHTS, profile, 7)
    return note, provider


GOOD = "বাংলাদেশের পণ্য রপ্তানি ৪ বিলিয়ন ডলারে পৌঁছেছে।"
MIXED = raw_note([EXPORTS, LOANS], what_happened="বাংলাদেশের পণ্য exportsের পরিমাণ ৪ বিলিয়ন ডলার।")


def test_a_note_with_a_mixed_word_is_asked_for_once_more(profile):  # noqa: F811
    note, provider = ask([MIXED, raw_note([EXPORTS, LOANS])], profile)
    assert note["what_happened"] == GOOD and note["mode"] == "full"
    first, second = provider.requests
    assert second.prompt.startswith(first.prompt) and "Bengali sentences: exportsের\n" in second.prompt[len(first.prompt):]


def test_an_english_phrase_left_standing_is_asked_about_too(profile):  # noqa: F811
    left = raw_note([EXPORTS, LOANS], what_happened="বাংলাদেশের পণ্য রপ্তানি lean season-এও ৪ বিলিয়ন ডলার।")
    note, provider = ask([left, raw_note([EXPORTS, LOANS])], profile)
    assert note["what_happened"] == GOOD and "Bengali sentences: lean season\n" in provider.requests[1].prompt


def test_better_words_are_not_bought_with_facts(profile):  # noqa: F811
    facts = [EXPORTS, LOANS, PHARMA]
    left = raw_note(facts, what_happened="বাংলাদেশের পণ্য রপ্তানি lean season-এও ৪ বিলিয়ন ডলার।")
    note, _ = ask([left, raw_note([EXPORTS])], profile)
    assert len(note["key_facts"]) == 3 and "lean season" in note["what_happened"]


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


def test_the_stand_in_model_is_not_asked_twice():
    # Offline runs: its notes quote the English source, and always the same way.
    waits = {"min_interval": 0, "max_retries": 0, "backoff_base": 0, "backoff_max": 0, "max_retry_after": 0}
    clients = [LLMClient(p, max_calls=36, **waits) for p in (MockProvider(), ScriptedProvider())]
    assert [c.spare_calls for c in clients] == [0, 36] and clients[0].remaining_calls == 36
    assert [FallbackClient([c]).spare_calls for c in clients] == [0, 36]
