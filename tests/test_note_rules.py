"""Note quality: grounding of Bengali figures and years, the prelims flag,
claims, follow-ups, headlines and reader-facing text (audit of 12 editions)."""

import pytest

from app.analysis import AnalysisRejected, implied_years, prelims_ok, standalone, validate_analysis
from app.grounding import verify_fact
from app.prompts import analysis_prompt
from app.syllabus import load_syllabus
from app.util import bengalify, extract_numbers

WEIGHTS = {"syllabus_relevance": 0.30, "significance": 0.25, "factual_density": 0.20, "written_potential": 0.15, "novelty": 0.10}
PUBLISHED = "2026-12-02T08:00:00+00:00"
SOURCE = (
    "Bangladesh's merchandise exports rose to $4 billion, up from $3.89 billion a year earlier. Export earnings were "
    "particularly strong in November, with pharmaceutical exports rising nearly 50 percent to $31 million. "
    "Outstanding loans stood at Tk 18.56 lakh crore at the end of September 2026, according to Bangladesh Bank data. "
    "Commerce Adviser Sk Bashir Uddin said the growth showed resilience. The ministry did not comment on the gas supply. "
    "Revenue was Tk 18,50,595 crore. Poland's foreign ministry condemned the missile strike against Ukraine."
)


@pytest.fixture
def profile(settings):
    return load_syllabus(settings.config_dir)


def fact(text, evidence, kind="number", prelims=True):
    return {"fact": text, "evidence": evidence, "kind": kind, "prelims": prelims}


def raw_note(facts, **kw):
    raw = {
        "relevant": True, "evidence_sufficient": True, "headline_bn": "রপ্তানি বেড়ে ৪ বিলিয়ন ডলার",
        "syllabus_topic": "bd_trade_industry", "categories": ["economy"],
        "likely_question": "বাংলাদেশের রপ্তানি বহুমুখীকরণের চ্যালেঞ্জ বিশ্লেষণ করুন।",
        "what_happened": "বাংলাদেশের পণ্য রপ্তানি ৪ বিলিয়ন ডলারে পৌঁছেছে।", "why_it_matters": "অর্থনীতি: রপ্তানি আয়ের প্রবণতা।",
        "key_facts": facts, "attributed_claims": [], "written_points": ["রপ্তানি আয় বাড়লে রিজার্ভ শক্তিশালী হয়।"],
        "whats_new": "", "background_context": "", "institutions": [],
        "scores": {"syllabus_relevance": 8, "significance": 8, "factual_density": 8, "written_potential": 8, "novelty": 8},
    }
    raw.update(kw)
    return raw


def validate(raw, profile, followup=None, source=SOURCE):
    return validate_analysis(raw, source, "Exports hit $4bn", PUBLISHED, WEIGHTS, profile, 7, followup)


EXPORTS = fact("২০২৬ সালের নভেম্বরে পণ্য রপ্তানি ৪ বিলিয়ন ডলার", "merchandise exports rose to $4 billion")
LOANS = fact("২০২৬ সালের সেপ্টেম্বর শেষে চলমান ঋণ ১৮.৫৬ লাখ কোটি টাকা", "Outstanding loans stood at Tk 18.56 lakh crore at the end of September 2026")
PHARMA = fact("নভেম্বরে ওষুধ রপ্তানি প্রায় ৫০ শতাংশ বেড়ে ৩১ মিলিয়ন ডলার", "particularly strong in November, with pharmaceutical exports rising nearly 50 percent to $31 million")


# ------------------------------------------------------------------ numbers and years
@pytest.mark.parametrize("text, expected", [
    ("১৮.৫৬ লাখ কোটি টাকা", {"18.56"}),  # was folded to 18.5600000, so Bengali figures failed grounding
    ("৪.৪০ লাখ টন", {"4.40"}),
    ("১৮ লাখ ৫৬ হাজার ১৬৯", {"1856169"}),
    ("৪১ হাজার ৮৭৯", {"41879"}),
    ("৩৩৯ দশমিক ১ লাখ", {"339.1"}),
    ("শূন্য দশমিক ৩০ শতাংশ", {"0.30"}),
])
def test_bengali_place_value_words_keep_decimals(text, expected):
    assert extract_numbers(text) == expected


def test_the_publication_year_may_be_named_without_being_quoted():
    years = implied_years(EXPORTS["fact"], PUBLISHED)
    assert years == {"2026"}  # November, the month before publication
    assert verify_fact(EXPORTS["fact"], EXPORTS["evidence"], SOURCE, years)
    assert not verify_fact(EXPORTS["fact"], EXPORTS["evidence"], SOURCE)  # the old behaviour
    # Only the year itself is exempt: a fiscal-year suffix must be quoted.
    assert not verify_fact("২০২৬-২৭ অর্থবছরে রপ্তানি ৪ বিলিয়ন ডলার", EXPORTS["evidence"], SOURCE, years)
    assert not verify_fact("২০২৪ সালে রপ্তানি ৪ বিলিয়ন ডলার", EXPORTS["evidence"], SOURCE, years)
    # A source that mentions last year does not make it a year the model may add.
    assert implied_years("২০২৫ সালে রপ্তানি ৪ বিলিয়ন ডলার", PUBLISHED) == {"2026"}


@pytest.mark.parametrize("text, published, expected", [
    ("২০২৬ সালের নভেম্বরে রপ্তানি", "2026-12-02T08:00:00+00:00", {"2026"}),  # the month before
    ("২০২৬ সালের ডিসেম্বরে রপ্তানি", "2026-12-02T08:00:00+00:00", {"2026"}),  # this month
    ("২০২৬ সালের ডিসেম্বরে রেমিট্যান্স", "2027-01-04T08:00:00+00:00", {"2026"}),  # last December
    # Next year's months, and earlier ones, could be either year: none is implied.
    ("৫ জানুয়ারির মধ্যে মতামত দিতে হবে এবং ২৫ জানুয়ারি শুনানি হবে", "2026-11-27T08:00:00+00:00", set()),
    ("এপ্রিলের মধ্যে ১৯ মিলিয়নেরও বেশি আফগান খাদ্য অনিরাপত্তার মুখে", "2026-12-01T08:00:00+00:00", set()),
    ("সেপ্টেম্বর শেষে চলমান ঋণ", "2026-12-02T08:00:00+00:00", set()),
    ("অক্টোবর ও নভেম্বরে রপ্তানি", "2026-12-02T08:00:00+00:00", set()),  # every month must have one
    # Bangladesh time: 00:30 on 1 December in Dhaka is 30 November in UTC.
    ("২০২৬ সালের ডিসেম্বরে রপ্তানি", "2026-11-30T18:30:00+00:00", {"2026"}),
    ("রপ্তানি বেড়েছে", None, set()),
    # December and January in a January story: either year could go on either month.
    ("ডিসেম্বরে ঘোষিত নীতি সুদহার জানুয়ারি থেকে কার্যকর", "2027-01-10T05:00:00+00:00", set()),
    ("নভেম্বর ও ডিসেম্বরে রপ্তানি", "2026-12-10T05:00:00+00:00", {"2026"}),
])
def test_implied_years_only_for_the_publication_month_and_the_month_before(text, published, expected):
    assert implied_years(text, published) == expected


def test_a_guessed_year_for_another_month_fails_grounding():
    source = "Remittances hit a record $3.24 billion in December, central bank data showed."
    evidence = "Remittances hit a record $3.24 billion in December"
    def ok(fact, published):
        return verify_fact(fact, evidence, source, implied_years(fact, published))
    assert ok("২০২৬ সালের ডিসেম্বরে রেকর্ড ৩.২৪ বিলিয়ন ডলার রেমিট্যান্স এসেছে", "2027-01-04T08:00:00+00:00")
    assert not ok("২০২৭ সালের ডিসেম্বরে রেকর্ড ৩.২৪ বিলিয়ন ডলার রেমিট্যান্স এসেছে", "2027-01-04T08:00:00+00:00")
    vat = "The new VAT rates will take effect from January 1 on 15 essential goods"
    def ok_vat(fact):
        return verify_fact(fact, vat, vat + ", the NBR said.", implied_years(fact, "2026-12-03T01:00:00+00:00"))
    # "From January" in a December story: the year is not the publication year, nor certain.
    assert not ok_vat("২০২৬ সালের ১ জানুয়ারি থেকে ১৫টি নিত্যপণ্যে নতুন ভ্যাট হার কার্যকর হবে")
    assert not ok_vat("২০২৭ সালের ১ জানুয়ারি থেকে ১৫টি নিত্যপণ্যে নতুন ভ্যাট হার কার্যকর হবে")
    assert ok_vat("১ জানুয়ারি থেকে ১৫টি নিত্যপণ্যে নতুন ভ্যাট হার কার্যকর হবে")  # kept, without a year


def test_a_year_the_quote_gives_in_words_may_be_named(profile):
    source = SOURCE + " Defaulted loans rose to 35.73 percent at the end of September this year. The tax takes effect from January next year."
    npl = fact("২০২৬ সালের সেপ্টেম্বর শেষে খেলাপি ঋণের হার ৩৫.৭৩ শতাংশ", "Defaulted loans rose to 35.73 percent at the end of September this year")
    tax = fact("২০২৭ সালের জানুয়ারি থেকে কর কার্যকর হবে", "The tax takes effect from January next year", kind="date")
    wrong = fact("২০২৬ সালের জানুয়ারি থেকে কর কার্যকর হবে", tax["evidence"], kind="date")
    note = validate(raw_note([EXPORTS, npl, tax, wrong]), profile, source=source)
    assert [f["fact"] for f in note["key_facts"]] == [EXPORTS["fact"], npl["fact"], tax["fact"]]


def test_a_dated_fact_for_an_earlier_month_needs_the_year_in_its_quote(profile):
    # September is neither the publication month nor the one before: "2026" has to be quoted.
    guessed = fact("২০২৬ সালের সেপ্টেম্বর শেষে চলমান ঋণ ১৮.৫৬ লাখ কোটি টাকা", "Outstanding loans stood at Tk 18.56 lakh crore at the end of September")
    yearless = fact("সেপ্টেম্বর শেষে চলমান ঋণ ১৮.৫৬ লাখ কোটি টাকা", guessed["evidence"])
    note = validate(raw_note([EXPORTS, guessed]), profile)
    assert [f["fact"] for f in note["key_facts"]] == [EXPORTS["fact"]]
    note = validate(raw_note([EXPORTS, yearless]), profile)
    assert [(f["fact"], f["prelims"]) for f in note["key_facts"]] == [(EXPORTS["fact"], True), (yearless["fact"], False)]
    note = validate(raw_note([EXPORTS, LOANS]), profile)  # quoted with its year
    assert [(f["fact"], f["prelims"]) for f in note["key_facts"]] == [(EXPORTS["fact"], True), (LOANS["fact"], True)]


def test_bengali_figures_and_dated_facts_survive_validation(profile):
    note = validate(raw_note([EXPORTS, LOANS]), profile)
    assert [f["fact"] for f in note["key_facts"]] == [EXPORTS["fact"], LOANS["fact"]]
    assert [f["prelims"] for f in note["key_facts"]] == [True, True]


# ------------------------------------------------------------------ prelims flag
@pytest.mark.parametrize("text, kind, ok", [
    ("নীতি সুদহার ১০ শতাংশ নির্ধারণ করেছে বাংলাদেশ ব্যাংক", "number", True),
    ("পরীক্ষাটি গতকাল সকাল ১০:২০টার দিকে শুরু হয়", "date", False),
    ("তিনি বুধবার ব্রাসেলসে ন্যাটোর পররাষ্ট্রমন্ত্রীদের সঙ্গে বৈঠক করেন", "other", False),
    ("মার্কো রুবিও বলেছেন, যুদ্ধ ছড়িয়ে পড়ার ঝুঁকি বাড়ছে", "other", False),
    ("একটি সূত্র জানায়, দাম ১৫ হাজার টাকা", "number", False),
    ("গাজায় ২২ হাজার শিশু নিহত হয়েছে", "number", False),
    ("এটি দেশের প্রথম অরেঞ্জ বন্ড", "other", False),
    ("জানুয়ারিতে নতুন মুদ্রানীতি ঘোষণা করা হবে", "date", False),  # a date without a year
    ("২০২৭ সালের জানুয়ারিতে নতুন মুদ্রানীতি ঘোষণা করা হবে", "date", True),
    ("defaulters-দের জন্য loan restructuring সুবিধা", "law_policy", False),
    ("সমন্বিত খাদ্যনিরাপত্তা স্তর শ্রেণিবিন্যাস (Integrated Food Security Phase Classification) প্রকাশিত", "other", True),
    ("বিশ্বব্যাংকের পূর্বাভাস অনুযায়ী প্রবৃদ্ধি ৪.৮ শতাংশ", "number", False),
    ("বুধ গ্রহের কক্ষপথে প্রবেশ করেছে বেপিকলম্বো", "other", True),  # বুধ the planet, not বুধবার
    ("বাংলাদেশের জনসংখ্যার ২৮ শতাংশ ১০-২৪ বছর বয়সী", "number", True),  # an age group is data
    ("৪৫ বছর বয়সী এক ব্যক্তি গ্রেপ্তার", "other", False),  # one person's age is not
    ("গ্রহাণু প্রতিরক্ষা [planetary defence] মিশনের প্রথম পর্যায় শেষ", "other", True),
    ("নভেম্বরে পণ্য রপ্তানি ৪ বিলিয়ন ডলার", "number", False),  # a month without its year
    ("২০২৬ সালের নভেম্বরে পণ্য রপ্তানি ৪ বিলিয়ন ডলার", "number", True),
])
def test_prelims_flag_only_for_durable_standalone_facts(text, kind, ok):
    assert prelims_ok(text, kind) is ok


def test_standalone_facts():
    assert standalone("২০২৬ সালের নভেম্বরে রপ্তানি ৪ বিলিয়ন ডলার")
    assert not standalone("আজ নিরাপত্তা পরিষদ জরুরি বৈঠক করবে")
    assert not standalone("তাদের দাবি মানা হয়েছে")


# ------------------------------------------------------------------ facts that are not facts
def test_months_must_be_in_the_evidence(profile):
    wrong_period = fact("জুলাই-নভেম্বর সময়ে ওষুধ রপ্তানি প্রায় ৫০ শতাংশ বেড়ে ৩১ মিলিয়ন ডলার", PHARMA["evidence"])
    note = validate(raw_note([EXPORTS, wrong_period, PHARMA]), profile)
    assert [f["fact"] for f in note["key_facts"]] == [EXPORTS["fact"], PHARMA["fact"]]
    # The publication month and the one before are exempt ("last month"), and মেয়র is not May.
    mayor = fact("মেয়র জানান, অক্টোবরে রপ্তানি ৪ বিলিয়ন ডলার", EXPORTS["evidence"], prelims=False)
    note = validate(raw_note([EXPORTS, mayor]), profile)
    assert len(note["key_facts"]) == 1  # অক্টোবর is not in the quote


def test_garbled_digit_grouping_is_dropped(profile):
    garbled = fact("রাজস্ব ১৮,৫০৫,৯৫ কোটি টাকা", "Revenue was Tk 18,50,595 crore")
    indian = fact("রাজস্ব ১৮,৫০,৫৯৫ কোটি টাকা", "Revenue was Tk 18,50,595 crore")
    note = validate(raw_note([EXPORTS, garbled, indian]), profile)
    assert [f["fact"] for f in note["key_facts"]] == [EXPORTS["fact"], indian["fact"]]


def test_no_comment_lines_and_restated_claims_are_not_key_facts(profile):
    no_comment = fact("মন্ত্রণালয় গ্যাস সরবরাহ নিয়ে মন্তব্য করেনি", "The ministry did not comment on the gas supply")
    said = fact("বাণিজ্য উপদেষ্টা বলেছেন প্রবৃদ্ধি সহনশীলতা দেখায়", "Commerce Adviser Sk Bashir Uddin said the growth showed resilience", prelims=False)
    claim = {"claim": "বাণিজ্য উপদেষ্টা বলেছেন প্রবৃদ্ধি সহনশীলতা দেখায়", "attributed_to": "শেখ বশির উদ্দীন, বাণিজ্য উপদেষ্টা",
             "evidence": "Commerce Adviser Sk Bashir Uddin said the growth showed resilience"}
    note = validate(raw_note([EXPORTS, no_comment, said], attributed_claims=[claim]), profile)
    assert [f["fact"] for f in note["key_facts"]] == [EXPORTS["fact"]]
    assert len(note["attributed_claims"]) == 1


def test_claim_speakers(profile):
    ev = "Poland's foreign ministry condemned the missile strike against Ukraine"
    claims = [
        {"claim": "পোল্যান্ডের পররাষ্ট্র মন্ত্রণালয় ইউক্রেনের বিরুদ্ধে ক্ষেপণাস্ত্র হামলার নিন্দা করেছে", "attributed_to": "পোল্যান্ড", "evidence": ev},
        {"claim": "প্রতিবেদন: হামলার নিন্দা", "attributed_to": "প্রতিবেদন", "evidence": ev},
        {"claim": "হামলার নিন্দা", "attributed_to": "aid plan / funding status", "evidence": ev},
    ]
    note = validate(raw_note([EXPORTS], attributed_claims=claims), profile)
    # The speaker is not cut out of a longer word ('পোল্যান্ড: ের বিরুদ্ধে ...' was sent once).
    assert [c["claim"] for c in note["attributed_claims"]] == [claims[0]["claim"]]
    stripped = validate(raw_note([EXPORTS], attributed_claims=[{**claims[0], "claim": "পোল্যান্ড: হামলার নিন্দা"}]), profile)
    assert stripped["attributed_claims"][0]["claim"] == "হামলার নিন্দা"


# ------------------------------------------------------------------ follow-ups
def test_followups_drop_facts_already_sent(profile):
    earlier = [EXPORTS["fact"], "চলমান ঋণ ১৮.৫৬ লাখ কোটি টাকা"]
    follow = {"event_id": "ev_old", "date": "2026-11-30", "headline": "রপ্তানি", "facts": earlier}
    with pytest.raises(AnalysisRejected, match="repeats the earlier story"):
        validate(raw_note([EXPORTS, LOANS, PHARMA]), profile, followup=follow)
    rich = raw_note([EXPORTS, LOANS, PHARMA, fact("ওষুধ রপ্তানি ৩১ মিলিয়ন ডলারে পৌঁছেছে, যা প্রায় ৫০ শতাংশ বেশি", PHARMA["evidence"], prelims=False)])
    # The last two say the same thing: still one new fact, so rejected.
    with pytest.raises(AnalysisRejected):
        validate(rich, profile, followup=follow)
    ok = raw_note([EXPORTS, PHARMA, fact("আগের বছর একই সময়ে রপ্তানি ছিল ৩.৮৯ বিলিয়ন ডলার", "up from $3.89 billion a year earlier")])
    note = validate(ok, profile, followup=follow)
    assert [f["fact"] for f in note["key_facts"]] == [PHARMA["fact"], ok["key_facts"][2]["fact"]]
    assert note["restated_dropped"] == 1
    # Without the earlier facts (older state), follow-ups are validated as before.
    assert validate(raw_note([EXPORTS]), profile, followup={"date": "2026-11-30"})["key_facts"]


def test_followup_prompt_lists_the_facts_already_sent(profile):
    prompt = analysis_prompt("h", "S", PUBLISHED, "full", "text", profile, {"date": "2026-11-30", "headline": "x", "facts": ["আগের তথ্য ১"]})
    assert "facts_already_sent" in prompt and "আগের তথ্য ১" in prompt


# ------------------------------------------------------------------ headline and reader-facing text
def test_headline_figures_must_be_grounded(profile):
    invented = validate(raw_note([EXPORTS], headline_bn="রপ্তানি বেড়ে ৫ বিলিয়ন ডলার"), profile)
    assert invented["headline_bn"] == EXPORTS["fact"]
    grounded = validate(raw_note([EXPORTS], headline_bn="রপ্তানি বেড়ে ৪ বিলিয়ন ডলার"), profile)
    assert grounded["headline_bn"] == "রপ্তানি বেড়ে ৪ বিলিয়ন ডলার"


def test_the_headline_is_cleaned_up_once(profile):
    """The fallback headline is the first fact as readers see it, not cleaned up a
    second time ('৫০-৬০ টাকা টাকা', review of 12-03)."""
    source = SOURCE + " Onion prices rose to Tk 140-Tk 150 per kg in Dhaka."
    onion = fact("ঢাকায় পেঁয়াজের কেজি Tk 140-Tk 150", "Onion prices rose to Tk 140-Tk 150 per kg")
    invented = validate(raw_note([onion, EXPORTS], headline_bn="পেঁয়াজের কেজি ২০০ টাকা"), profile, source=source)
    assert invented["key_facts"][0]["fact"] == "ঢাকায় পেঁয়াজের কেজি ১৪০-১৫০ টাকা"
    assert invented["headline_bn"] == "ঢাকায় পেঁয়াজের কেজি ১৪০-১৫০ টাকা"
    model = validate(raw_note([onion, EXPORTS], headline_bn="পেঁয়াজের কেজি Tk 140-Tk 150"), profile, source=source)
    assert model["headline_bn"] == "পেঁয়াজের কেজি ১৪০-১৫০ টাকা"


def test_no_meta_text_or_topic_ids_reach_readers(profile):
    raw = raw_note(
        [EXPORTS],
        why_it_matters="[bd_trade_industry] রপ্তানি বহুমুখীকরণ বোঝার জন্য জরুরি। এটি সিলেবাসের অংশ, বিসিএস-এ প্রশ্ন আসতে পারে।",
        written_points=["রপ্তানি আয় রিজার্ভকে শক্তিশালী করে।", "এখানে নীতির প্রভাব দেখানো যায়।"],
        likely_question="সংবাদটির আলোকে বাংলাদেশের রপ্তানি খাতের চ্যালেঞ্জ বিশ্লেষণ করুন।",
    )
    note = validate(raw, profile)
    assert note["why_it_matters"] == "রপ্তানি বহুমুখীকরণ বোঝার জন্য জরুরি।"
    assert note["written_points"] == ["রপ্তানি আয় রিজার্ভকে শক্তিশালী করে।"]
    assert note["likely_question"] == "বাংলাদেশের রপ্তানি খাতের চ্যালেঞ্জ বিশ্লেষণ করুন।"
    for q in ("বিবিসির বিশ্লেষণ ও তার তাৎপর্য আলোচনা করুন।", "loan restructuring policy আলোচনা করুন।",
              "মানব উন্নয়ন সূচকের উপাদান এবং প্রতিবেদনটির প্রধান প্রবণতাগুলো আলোচনা করুন।"):
        assert validate(raw_note([EXPORTS], likely_question=q), profile)["likely_question"] == ""
    # A named report is a fair basis for a BPSC question; only "this news/report" is cut.
    named = "খাদ্য উৎপাদন বাড়ার পরও ক্ষুধা কেন রয়ে গেছে? FAO-এর প্রতিবেদনের আলোকে আলোচনা করুন।"
    assert validate(raw_note([EXPORTS], likely_question=named), profile)["likely_question"] == named
    mid = "রপ্তানি খাতের চ্যালেঞ্জ, সংবাদটির আলোকে, বিশ্লেষণ করুন।"
    assert validate(raw_note([EXPORTS], likely_question=mid), profile)["likely_question"] == "রপ্তানি খাতের চ্যালেঞ্জ বিশ্লেষণ করুন।"


@pytest.mark.parametrize("text, expected", [
    ("চলমান ঋণ Tk 18.56 lakh crore।", "চলমান ঋণ ১৮.৫৬ লাখ কোটি টাকা।"),
    ("রপ্তানি $2.1 billion", "রপ্তানি ২.১ বিলিয়ন ডলার"),
    ("মূল্যস্ফীতি 32.78 percent", "মূল্যস্ফীতি ৩২.৭৮ শতাংশ"),
    ("FY25 বাজেট", "২০২৪-২৫ অর্থবছর বাজেট"),
    ("FY2025-26 অর্থবছরে", "২০২৫-২৬ অর্থবছরে"),
    ("FY26-এর লক্ষ্য", "২০২৫-২৬ অর্থবছরের লক্ষ্য"),
    ("FY2025-26 সালে ১৩৮ মিলিয়ন টন", "২০২৫-২৬ অর্থবছরে ১৩৮ মিলিয়ন টন"),
    ("FY26 সালের বাজেট", "২০২৫-২৬ অর্থবছরের বাজেট"),
    ("Tk ২২,২১৩ কোটির প্রকল্প", "২২,২১৩ কোটি টাকার প্রকল্প"),
    ("১৫০ yards এর মধ্যে", "১৫০ গজ এর মধ্যে"),
    ("১৭,000 জন", "১৭,০০০ জন"),
    ("COP31, G20, H5N1, COVID-19 ও 5G", "COP31, G20, H5N1, COVID-19 ও 5G"),
    # Abbreviated and case-marked units (review of 12-03: these garbled the amount).
    ("লক্ষ্য Tk 60,000cr নির্ধারণ", "লক্ষ্য ৬০,০০০ কোটি টাকা নির্ধারণ"),
    ("বিশ্বব্যাংক $400m দেবে", "বিশ্বব্যাংক ৪০০ মিলিয়ন ডলার দেবে"),
    ("$1.3tn", "১.৩ ট্রিলিয়ন ডলার"),
    ("$7.25b", "৭.২৫ বিলিয়ন ডলার"),
    ("বাজেট Tk 7.9 লাখ কোটিতে দাঁড়িয়েছে", "বাজেট ৭.৯ লাখ কোটি টাকায় দাঁড়িয়েছে"),
    ("Tk 58,643 কোটিরও বেশি", "৫৮,৬৪৩ কোটি টাকারও বেশি"),
    ("$২০ বিলিয়নে পৌঁছেছে", "২০ বিলিয়ন ডলারে পৌঁছেছে"),
    ("$4 বিলিয়নের রপ্তানি", "৪ বিলিয়ন ডলারের রপ্তানি"),
    ("Tk 500 crores", "৫০০ কোটি টাকা"),
    # A case ending after a hyphen moves to the currency word, and a rejected
    # 'lakh crore' or range is never retried as 'lakh' or its first figure (review of 12-03).
    ("প্রকল্পের ব্যয় Tk 1.39 lakh crore-এ পৌঁছেছে।", "প্রকল্পের ব্যয় ১.৩৯ লাখ কোটি টাকায় পৌঁছেছে।"),
    ("ঋণ $113.43 বিলিয়ন-এ পৌঁছেছে", "ঋণ ১১৩.৪৩ বিলিয়ন ডলারে পৌঁছেছে"),
    ("Tk 500-600 crore-এর প্রকল্প", "৫০০-৬০০ কোটি টাকার প্রকল্প"),
    ("$4-5 billion-এর রপ্তানি", "৪-৫ বিলিয়ন ডলারের রপ্তানি"),
    ("Tk 500 crore-এরও বেশি", "৫০০ কোটি টাকারও বেশি"),
    ("$400m-এর ঋণ", "৪০০ মিলিয়ন ডলারের ঋণ"),
    ("Tk 5,000-এর বেশি", "৫,০০০ টাকার বেশি"),
    ("Tk 1.39 lakhs crore", "১.৩৯ লাখ কোটি টাকা"),
    ("Tk 1.39 লাখ কোটির", "১.৩৯ লাখ কোটি টাকার"),
    # 'Thousand crore' is one unit; an amount in parts keeps the currency out of
    # its middle and every figure as written (review of 12-03).
    ("ব্যয় Tk 22 হাজার কোটি ছাড়িয়েছে।", "ব্যয় ২২ হাজার কোটি টাকা ছাড়িয়েছে।"),
    ("Tk 50 thousand crore-এর প্রকল্প", "৫০ হাজার কোটি টাকার প্রকল্প"),
    ("Tk 10 thousand crores", "১০ হাজার কোটি টাকা"),
    ("$16 হাজার কোটির", "১৬ হাজার কোটি ডলারের"),
    ("Tk 50 হাজারের বেশি", "৫০ হাজার টাকার বেশি"),
    ("50 thousand crore", "৫০ হাজার কোটি"),
    ("খেলাপি ঋণ Tk ৬ লাখ ২৭ হাজার ৪০৪ কোটি।", "খেলাপি ঋণ Tk ৬ লাখ ২৭ হাজার ৪০৪ কোটি।"),
    ("সোনার ভরি Tk 1 lakh 99 thousand 454", "সোনার ভরি Tk ১ লাখ ৯৯ হাজার ৪৫৪"),
    ("Tk 5 crore 50 lakh", "Tk ৫ কোটি ৫০ লাখ"),
    ("$1 billion 200 million", "$১ বিলিয়ন ২০০ মিলিয়ন"),
    ("6 lakh 27 thousand", "৬ লাখ ২৭ হাজার"),
    ("Tk 500 crore ২০২৫-২৬ অর্থবছরে", "৫০০ কোটি টাকা ২০২৫-২৬ অর্থবছরে"),
    ("বরাদ্দের Tk 500 কোটির 200 কোটি ব্যয় হয়েছে।", "বরাদ্দের ৫০০ কোটি টাকার ২০০ কোটি ব্যয় হয়েছে।"),
    ("সরকার Tk 500 কোটিতে ১০ লাখ টন চাল কিনবে।", "সরকার ৫০০ কোটি টাকায় ১০ লাখ টন চাল কিনবে।"),
    ("Tk 50 কোটি ১০ কোটিপতির হিসাবে", "৫০ কোটি টাকা ১০ কোটিপতির হিসাবে"),
    ("Tk 500 কোটি\n২ লাখ মানুষ উপকৃত", "৫০০ কোটি টাকা\n২ লাখ মানুষ উপকৃত"),
    ("Tk 6 lakh\u00a027 thousand", "Tk ৬ লাখ\u00a0২৭ হাজার"),
    ("5,000 yards-এFY26", "৫,০০০ গজ-এFY26"),
    # A case ending after a measure joins its word; a figure written in Latin
    # stays in one script (review of 12-03).
    ("শুল্ক ১৭%-এ নামানো হয়েছে", "শুল্ক ১৭ শতাংশে নামানো হয়েছে"),
    ("অনুপাত 45.2 percent-এর বেশি", "অনুপাত ৪৫.২ শতাংশের বেশি"),
    ("৭.৩%-তে সীমিত", "৭.৩ শতাংশে সীমিত"),
    ("5 percentage points-এ", "৫ শতাংশ পয়েন্টে"),
    ("সীমান্তের ১৫০ yards-এর মধ্যে", "সীমান্তের ১৫০ গজের মধ্যে"),
    ("হার ১৭%-এখন", "হার ১৭ শতাংশ-এখন"),
    ("PM2.5 মাত্রা", "PM2.5 মাত্রা"),
    ("3.5G নেটওয়ার্ক", "3.5G নেটওয়ার্ক"),
    ("food aid for 7.3m people", "food aid for 7.3m people"),
    ("০৩.12.2026 তারিখে", "০৩.১২.২০২৬ তারিখে"),
    # A repeated currency is one range; a currency word already there is not doubled.
    ("কেজি Tk 140-Tk 150 দরে", "কেজি ১৪০-১৫০ টাকা দরে"),
    ("$4-$5 billion", "৪-৫ বিলিয়ন ডলার"),
    ("Tk ১.৩৯ লাখ কোটি টাকার বাজেট", "১.৩৯ লাখ কোটি টাকার বাজেট"),
    ("$5 billion মার্কিন ডলার", "৫ বিলিয়ন মার্কিন ডলার"),
    ("$1-এর বিপরীতে Tk 122", "১ ডলারের বিপরীতে ১২২ টাকা"),
    # Left as they are when the amount does not end cleanly: the figure never changes.
    ("Tk 1.39 lakh crore-এমন", "Tk ১.৩৯ লাখ কোটি-এমন"),
    ("Tk 500-600 crore-এমন", "Tk ৫০০-৬০০ কোটি-এমন"),
    ("Tk 1.39 লাখ-কোটি", "Tk ১.৩৯ লাখ-কোটি"),
    ("Tk 5-6th", "Tk ৫-6th"),
    ("যথাক্রমে Tk 500 ও 600 কোটি", "যথাক্রমে Tk ৫০০ ও ৬০০ কোটি"),
    ("$4 থেকে $5 billion", "$৪ থেকে ৫ বিলিয়ন ডলার"),
    ("Tk 10-lakh", "Tk ১০-lakh"),
    ("Tk 17k", "Tk 17k"),
    ("R$5 billion", "R$৫ বিলিয়ন"),
    ("A$1.2 billion", "A$১.২ বিলিয়ন"),
    ("The 188pp report", "The 188pp report"),
    ("FY99", "১৯৯৮-৯৯ অর্থবছর"),
    # Six digits and more in Western groups are grouped the Bangladeshi way.
    ("টার্মিনালটি 230,000 বর্গমিটার", "টার্মিনালটি ২,৩০,০০০ বর্গমিটার"),
    ("প্রায় ৯০০,০০০ মানুষ", "প্রায় ৯,০০,০০০ মানুষ"),
    ("১,২০০,০০০ টন", "১২,০০,০০০ টন"),
    ("Tk 230,000", "২,৩০,০০০ টাকা"),
    ("$50,000,000", "৫,০০,০০,০০০ ডলার"),
    ("1,234,567.89", "১২,৩৪,৫৬৭.৮৯"),
    ("৭৩০,০০০-এরও বেশি, যা", "৭,৩০,০০০-এরও বেশি, যা"),
    ("২৩০,০০০, ২৪০,০০০ ও ২৫০,০০০", "২,৩০,০০০, ২,৪০,০০০ ও ২,৫০,০০০"),
    ("৭২,০০০ জন ও ৬,২৭,৪০০ টাকা", "৭২,০০০ জন ও ৬,২৭,৪০০ টাকা"),
    ("১৯৭১,১৯৯১ ও ১,২,৩", "১৯৭১,১৯৯১ ও ১,২,৩"),
    ("ISBN-978,123,456", "ISBN-978,123,456"),
    # A list without spaces stays a list (review of the late fixes).
    ("দণ্ডবিধির ৩০২,৩০৭ ও ৩৪ ধারায় মামলা", "দণ্ডবিধির ৩০২,৩০৭ ও ৩৪ ধারায় মামলা"),
    ("অনুচ্ছেদ ১০২,১০৩", "অনুচ্ছেদ ১০২,১০৩"),
    ("১০০,২০০ ও ৫০০ টাকার নোট", "১০০,২০০ ও ৫০০ টাকার নোট"),
    ("ISBN: 978,123,456", "ISBN: ৯৭৮,১২৩,৪৫৬"),
    ("২৩০,০০০ ও ২৪০,০০০ টাকা", "২,৩০,০০০ ও ২,৪০,০০০ টাকা"),
    # ...and so does one with its label after it (final review of 12-04).
    ("দণ্ডবিধির ৩০২,৩০৪ ধারায় মামলা", "দণ্ডবিধির ৩০২,৩০৪ ধারায় মামলা"),
    ("সংবিধানের ১০২,১০৩ অনুচ্ছেদ", "সংবিধানের ১০২,১০৩ অনুচ্ছেদ"),
    ("৩০২,৩০৪ নং ধারা", "৩০২,৩০৪ নং ধারা"),
    ("২৩০,০০০ জনের বিরুদ্ধে ধারা অনুযায়ী মামলা", "২,৩০,০০০ জনের বিরুদ্ধে ধারা অনুযায়ী মামলা"),
    # Pounds, euros and degrees, as notes of 11-23, 11-26 and 12-04 had them.
    ("অতিরিক্ত £৫m নতুন অর্থায়ন", "অতিরিক্ত ৫ মিলিয়ন পাউন্ড নতুন অর্থায়ন"),
    ("£1.2 billion-এর তহবিল", "১.২ বিলিয়ন পাউন্ডের তহবিল"),
    ("€20 billion ও €500", "২০ বিলিয়ন ইউরো ও ৫০০ ইউরো"),
    ("€750 billion-এর তহবিলে", "৭৫০ বিলিয়ন ইউরোর তহবিলে"),
    ("১.৫°C উষ্ণায়ন সীমা", "১.৫ ডিগ্রি সেলসিয়াস উষ্ণায়ন সীমা"),
    ("১.৫°সে লক্ষ্য", "১.৫ ডিগ্রি সেলসিয়াস লক্ষ্য"),
    ("তাপমাত্রা প্রায় -180C থেকে 450C পর্যন্ত", "তাপমাত্রা প্রায় মাইনাস ১৮০ ডিগ্রি সেলসিয়াস থেকে ৪৫০ ডিগ্রি সেলসিয়াস পর্যন্ত"),
    ("প্রাক-শিল্প যুগের তুলনায় ২C-এর বেশি", "প্রাক-শিল্প যুগের তুলনায় ২ ডিগ্রি সেলসিয়াসের বেশি"),
    ("উষ্ণতা ১.৫-২°C বেশি", "উষ্ণতা ১.৫-২ ডিগ্রি সেলসিয়াস বেশি"),
    ("বিধি ৫C অনুযায়ী", "বিধি ৫C অনুযায়ী"),  # a section, not a temperature
])
def test_bengalify(text, expected):
    assert bengalify(text) == expected
    assert extract_numbers(bengalify(text)) >= extract_numbers(text)
    assert bengalify(expected) == expected  # a second pass changes nothing


@pytest.mark.parametrize("text, expected", [
    ("১৮.1 মিলিয়ন মানুষ", "১৮.১ মিলিয়ন মানুষ"),  # a model slip in a stored quiz stem (weekly of 12-04)
    ("১,000 কোটি টাকা", "১,০০০ কোটি টাকা"),
    ("২০২৬ সালের COP31 সম্মেলনে", "২০২৬ সালের COP31 সম্মেলনে"),
    ("Industry 100 তালিকায় ২০২৫ সালে", "Industry 100 তালিকায় ২০২৫ সালে"),
    ("H5N1 ও COVID-19", "H5N1 ও COVID-19"),
    ("", ""),
])
def test_a_number_written_in_both_digit_sets_takes_bengali_digits(text, expected):
    from app.util import unify_digits

    assert unify_digits(text) == expected
    assert extract_numbers(unify_digits(text)) == extract_numbers(text)


@pytest.mark.parametrize("bengali, english", [
    ("৮ লাখ টাকা", "Tk 8 lakh"), ("৫০ হাজার মানুষ", "50 thousand people"), ("১৮.৫৬ লাখ কোটি", "Tk 18.56 lakh crore"),
    ("১ লাখ ৩৪ হাজার ৩৯৬", "1 lakh 34 thousand 396"),
])
def test_place_value_words_read_the_same_in_both_languages(bengali, english):
    assert extract_numbers(bengali) == extract_numbers(english)


def test_facts_are_written_in_bengali_digits_and_units(profile):
    english = fact("চলমান ঋণ Tk 18.56 lakh crore", LOANS["evidence"])
    note = validate(raw_note([english]), profile)
    assert note["key_facts"][0]["fact"] == "চলমান ঋণ ১৮.৫৬ লাখ কোটি টাকা"
    assert note["key_facts"][0]["evidence"] == LOANS["evidence"]  # the quote stays verbatim


def test_quiz_and_weekly_revision_skip_facts_that_do_not_stand_alone():
    from datetime import date

    from app.questions import build_fact_pool
    from app.revision import digest_story, render_weekly, weekly_fact_pool

    relative, dated = "আজ নিরাপত্তা পরিষদ জরুরি বৈঠক করবে", "২০২৬ সালের নভেম্বরে রপ্তানি ৪ বিলিয়ন ডলার"
    story = {"event_id": "e1", "primary_url": "https://example.com/a", "primary_source": "X",
             "analysis": {"headline_bn": "h", "categories": ["economy"], "key_facts": [
                 {"fact": relative, "evidence": "x", "prelims": True}, {"fact": dated, "evidence": "y", "prelims": True}]}}
    assert [f["fact"] for f in build_fact_pool([story])] == [dated]
    assert digest_story(story)["f"] == [dated]
    # Digests saved before the check are cleaned when read.
    old = [("2026-11-25", {"h": "h", "f": [relative, dated], "g": [], "score": 9})]
    assert relative not in "\n".join(render_weekly(old, date(2026, 11, 22), date(2026, 11, 28), []))
    assert [f["fact"] for f in weekly_fact_pool(old)] == [dated]


# ---------------------------------------------------------------- Bangladesh dates and month names
def test_story_dates_are_bangladesh_dates():
    from app.analysis import month_years
    from app.questions import build_fact_pool
    from app.util import dhaka_time

    late = "2026-12-31T18:30:00+00:00"  # 00:30 on 1 January 2027 in Dhaka
    assert dhaka_time(late).date().isoformat() == "2027-01-01"
    assert month_years(late) == (2027, {1: 2027, 12: 2026})
    assert implied_years("জানুয়ারি থেকে কার্যকর", late) == {"2027"}
    assert implied_years("জানুয়ারি থেকে কার্যকর", "2027-01-01") == {"2027"}  # a Bangladesh date stays that date
    story = {
        "event_id": "e1", "primary_url": "https://example.com/a", "primary_source": "X", "published_at": late,
        "analysis": {"headline_bn": "নতুন ভ্যাট হার", "categories": ["economy"], "static_gk": [], "key_facts": [
            {"fact": "জানুয়ারি থেকে ১৫টি পণ্যে নতুন ভ্যাট হার কার্যকর।", "evidence": "new VAT rates on 15 goods from January",
             "kind": "number", "prelims": True}]},
    }
    (entry,) = build_fact_pool([story])
    assert (entry["year"], entry["published"]) == ("2027", "2027-01-01")


@pytest.mark.parametrize("quote", ["Remittances rose 22 percent to $3.2 billion in December from the same month last year", "ডিসেম্বরে এসেছে ৩.২ বিলিয়ন ডলার, গত বছরের একই মাসের চেয়ে ২২ শতাংশ বেশি"])
def test_a_january_story_on_december_compares_with_the_year_before(quote):
    from app.analysis import quoted_years

    assert quoted_years(quote, "2027-01-03T04:00:00+00:00") == {"2026", "2025"}
    assert quoted_years(quote, "2026-12-03T04:00:00+00:00") == {"2025"}
    assert quoted_years("Remittances rose 22 percent last year", "2027-01-03T04:00:00+00:00") == {"2026"}


@pytest.mark.parametrize("text, expected", [
    ("লং মার্চ কর্মসূচি ঘোষণা", set()),
    ("লং-মার্চে যোগ দেন", set()),
    ("মার্চ টু ঢাকা কর্মসূচি", set()),
    ("মার্চেন্ট ব্যাংকের মুনাফা", set()),
    ("জুলাই জাতীয় সনদে সই", set()),
    ("জুলাই সনদ বাস্তবায়ন", set()),
    ("জুলাই গণঅভ্যুত্থানের শহীদ", set()),
    ("দাম কমেছে", set()),
    ("জুলাই-আগস্টে রপ্তানি", {7, 8}),
    ("৫ মার্চ থেকে কার্যকর", {3}),
    ("মে মাসে মূল্যস্ফীতি", {5}),
    # After a day number জুলাই is the month again; English month names count too.
    ("আবু সাঈদ ১৬ জুলাই শহীদ হন", {7}),
    ("১৬ই জুলাই আন্দোলনকারীরা", {7}),
    ("নিউজিল্যান্ডে October 10 সাধারণ নির্বাচন", {10}),
])
def test_month_words_inside_names_are_not_months(text, expected):
    from app.analysis import months_named

    assert months_named(text) == expected


def test_a_month_must_be_in_the_quote_unless_it_is_a_name_or_this_or_last_month():
    from app.analysis import _months_supported

    assert _months_supported("মে মাসে রপ্তানি বেড়েছে", "Exports rose in May", None)
    assert not _months_supported("মে মাসে রপ্তানি বেড়েছে", "Exports may rise", None)  # the verb
    assert not _months_supported("জুলাই-আগস্টে রপ্তানি বেড়েছে", "Exports rose in July", None)
    assert _months_supported("জুলাই সনদ বাস্তবায়নে কমিশন", "a commission to implement the charter", None)
    # The publication month and the one before: the source may say "this month".
    assert _months_supported("ডিসেম্বরে রপ্তানি বেড়েছে", "Exports rose this month", PUBLISHED)
    assert not _months_supported("সেপ্টেম্বরে রপ্তানি বেড়েছে", "Exports rose", PUBLISHED)


def test_a_may_figure_keeps_its_month_in_the_quiz_stem():
    from app.questions import stem_problem

    may = {"fact": "মে মাসে মূল্যস্ফীতি ৯ শতাংশে নেমেছে।", "evidence": "Inflation eased to 9 percent in May",
           "basis": "article", "story": "মূল্যস্ফীতি কমেছে", "published": "2026-06-03", "year": "2026"}
    options = ["৮ শতাংশ", "৯ শতাংশ", "১০ শতাংশ", "১১ শতাংশ"]
    assert stem_problem("মূল্যস্ফীতি কত শতাংশে নেমেছে?", options, may) == "stem leaves out the month or quarter its fact states"
    assert stem_problem("মে মাসে মূল্যস্ফীতি কত শতাংশে নেমেছে?", options, may) == "stem names a month or quarter without its year"
    assert stem_problem("২০২৬ সালের মে মাসে মূল্যস্ফীতি কত শতাংশে নেমেছে?", options, may) is None


def test_the_summary_and_headline_get_the_publication_year_only_where_it_is_certain(profile):
    """'From January 1' in a December story is next January: the summary
    sentence and headline that call it 2026 go (review of 12-03)."""
    from app.analysis import allowed_numbers_for
    from app.grounding import filter_unsupported_sentences

    vat = "The new VAT rates will take effect from January 1 on 15 essential goods, the NBR said."
    assert "2026" not in allowed_numbers_for(vat, "VAT", PUBLISHED)
    years = lambda sentence: implied_years(sentence, PUBLISHED)  # noqa: E731
    text, dropped = filter_unsupported_sentences(
        "২০২৬ সালের ১ জানুয়ারি থেকে ১৫টি পণ্যে নতুন ভ্যাট হার কার্যকর হবে। ২০২৬ সালে এনবিআর ১৫টি পণ্যের ভ্যাট বদলেছে।",
        allowed_numbers_for(vat, "VAT", PUBLISHED), None, years)
    assert dropped == 1 and text == "২০২৬ সালে এনবিআর ১৫টি পণ্যের ভ্যাট বদলেছে।"
    note = validate(raw_note([fact("১ জানুয়ারি থেকে ১৫টি নিত্যপণ্যে নতুন ভ্যাট হার কার্যকর হবে", "take effect from January 1 on 15 essential goods")],
                             headline_bn="২০২৬ সালের ১ জানুয়ারি থেকে ১৫ পণ্যে নতুন ভ্যাট হার",
                             what_happened="১৫টি নিত্যপণ্যে নতুন ভ্যাট হার কার্যকর হবে।"), profile, source=vat)
    assert "২০২৬" not in note["headline_bn"]


def test_a_quarter_without_its_year_is_not_quizzed_and_a_stem_cannot_add_a_month():
    from app.questions import quizzable, stem_problem

    q4 = "গোল্ডম্যান স্যাকস চতুর্থ প্রান্তিকের জিডিপি প্রবৃদ্ধির অনুমান ২.২ শতাংশ করেছে।"
    assert not quizzable(q4, "2027-01-28")  # October-December is reported in January
    assert quizzable("২০২৬ সালের চতুর্থ প্রান্তিকে জিডিপি প্রবৃদ্ধি ২.২ শতাংশ।", "2027-01-28")
    vat = {"fact": "১৫টি নিত্যপণ্যে নতুন ভ্যাট হার কার্যকর হবে।", "evidence": "x", "basis": "article", "story": "",
           "published": "2026-12-03", "year": "2026"}
    options = ["১০টি", "১৫টি", "২০টি", "২৫টি"]
    # The stem's own January is next year's: the publication year may not go on it.
    assert stem_problem("২০২৬ সালের জানুয়ারি থেকে কতটি নিত্যপণ্যে নতুন ভ্যাট হার কার্যকর হবে?", options, vat) == \
        "stem states a number or year the fact does not"


def test_the_weekly_quiz_dates_a_fact_by_its_story_not_the_edition():
    from datetime import date

    from app.revision import digest_story, weekly_fact_pool

    story = {"event_id": "e1", "primary_url": "https://example.com/a", "primary_source": "X",
             "published_at": "2026-12-31T09:00:00+00:00",  # 15:00 on 31 December in Dhaka
             "analysis": {"headline_bn": "নীতি সুদহার অপরিবর্তিত", "categories": ["economy"], "static_gk": [], "key_facts": [
                 {"fact": "বাংলাদেশ ব্যাংক নীতি সুদহার ১০ শতাংশে অপরিবর্তিত রেখেছে।", "evidence": "e", "prelims": True}]}}
    digest = digest_story(story)
    assert digest["p"] == "2026-12-31"
    (entry,) = weekly_fact_pool([("2027-01-01", digest)], today=date(2027, 1, 1))  # the Friday 1 January edition
    assert (entry["published"], entry["year"]) == ("2026-12-31", "2026")
    old = {k: v for k, v in digest.items() if k != "p"}  # digests saved before "p": the edition date, as before
    assert weekly_fact_pool([("2027-01-01", old)], today=date(2027, 1, 1))[0]["published"] == "2027-01-01"


def test_a_quarter_never_gets_an_implied_year_and_the_word_alone_is_not_one():
    """A January story's yearless "fourth quarter" is last year's: the
    publication year kept a wrong 2027 and dropped the right 2026. And
    "প্রান্তিক গোষ্ঠী" (marginalised groups) or "ত্রৈমাসিক ব্যয়" is not a
    quarter (review of 12-03)."""
    from app.analysis import implied_years
    from app.questions import quizzable

    january = "2027-01-30T13:30:00+00:00"
    assert implied_years("২০২৭ সালের চতুর্থ প্রান্তিকে যুক্তরাষ্ট্রের জিডিপি ২.৩ শতাংশ বেড়েছে।", january) == frozenset()
    assert implied_years("অক্টোবর-ডিসেম্বর প্রান্তিকে জিডিপি বেড়েছে।", january) == frozenset()
    assert implied_years("যুক্তরাষ্ট্রের জিডিপি ২.৩ শতাংশ বেড়েছে।", january) == {"2027"}
    assert quizzable("বাংলাদেশ ব্যাংক প্রান্তিক গোষ্ঠী, ক্ষুদ্র ব্যবসা ও শিক্ষার্থীদের জন্য পুনঃঅর্থায়ন স্কিমের আকার দ্বিগুণ করে ১,৫০০ করেছে।",
                     "2026-11-14")
    assert quizzable("কারখানাগুলোর গড় ত্রৈমাসিক জ্বালানি ব্যয় ৫ শতাংশ বেড়ে ৩.৩২ কোটি টাকা হয়েছে।", "2026-11-25")
    for quarter in ("প্রতিবেদন অনুযায়ী, তৃতীয় প্রান্তিকে বাণিজ্য জিডিপি প্রবৃদ্ধি থেকে ৩.২১ শতাংশ পয়েন্ট কমিয়েছিল।",
                    "জাতীয় রাজস্ব বোর্ড প্রথম প্রান্তিকের ৯২,০০০ কোটি টাকার লক্ষ্যমাত্রার চেয়ে ৪২,০০০ কোটি টাকা কম আদায় করেছে।",
                    "জুলাই-সেপ্টেম্বর প্রান্তিকে রপ্তানি ১২ শতাংশ বেড়েছে।",
                    "৩য় প্রান্তিক শেষে ব্যাংক খাতে খেলাপি ঋণ দাঁড়িয়েছে ৪ লাখ ২০ হাজার কোটি টাকা।",
                    "সর্বশেষ ত্রৈমাসিক প্রতিবেদন অনুযায়ী খেলাপি ঋণ ৪ লাখ কোটি টাকা ছাড়িয়েছে।",
                    "চলতি প্রান্তিক শেষে রপ্তানি ১২ শতাংশ বাড়বে বলে আশা করা হচ্ছে।",
                    # Prefixed forms the word-start rule had stopped reading (final review of 12-04).
                    "বিগত প্রান্তিক শেষে রপ্তানি ১২ শতাংশ বেড়েছে।",
                    "এরপরের প্রান্তিক শেষে রপ্তানি ১২ শতাংশ বাড়বে বলে আশা করা হচ্ছে।",
                    "পূর্ববর্তী প্রান্তিক শেষে রপ্তানি ১২ শতাংশ বেড়েছে।"):
        assert not quizzable(quarter, "2026-11-29")
    # The word "marginal" after a month or "শেষ" inside a longer word is no quarter (review of the 12-03 fixes).
    for marginal in ("২০২৬ সালের নভেম্বরে গ্রামে প্রান্তিক কৃষকদের জন্য ৫০০ কোটি টাকার তহবিল ঘোষণা করা হয়।",
                     "২০২৬ সালের নভেম্বরে বিশেষ প্রান্তিক জনগোষ্ঠীর জন্য ৫০০ কোটি টাকার তহবিল ঘোষণা করা হয়।",
                     "২০২৬ সালের নভেম্বরে এই প্রান্তিক কৃষকদের জন্য ৫০০ কোটি টাকার তহবিল ঘোষণা করা হয়।"):
        assert implied_years(marginal, "2026-12-02T08:00:00+00:00") == {"2026"}


def test_a_threads_facts_are_dated_by_their_own_stories_in_the_weekly_quiz():
    """The pipeline builds the weekly pool from top_entries, whose thread
    entries dropped "p": every fact of a thread led by a 31 December story
    was dated 1 January 2027 (review of 12-03)."""
    from datetime import date

    from app.revision import top_entries, weekly_fact_pool

    old = ("2026-12-29", {"h": "রিজার্ভ ৩০ বিলিয়ন ডলার ছাড়াল", "topic": "reserve", "subject": "economy", "score": 80.0,
                          "f": ["বৈদেশিক মুদ্রার রিজার্ভ ৩০ বিলিয়ন ডলার ছাড়িয়েছে।"], "g": [], "gq": [], "q": "",
                          "u": "https://example.com/r1", "src": "X", "eid": "ev_r1", "p": "2026-12-28"})
    new = ("2027-01-01", {"h": "রিজার্ভ ৩২ বিলিয়ন ডলারে পৌঁছাল", "topic": "reserve", "subject": "economy", "score": 82.0,
                          "f": ["বৈদেশিক মুদ্রার রিজার্ভ ৩২ বিলিয়ন ডলারে পৌঁছেছে।"], "g": [], "gq": [], "q": "",
                          "u": "https://example.com/r2", "src": "X", "eid": "ev_r2", "fu": "ev_r1", "p": "2026-12-31"})
    (top,) = top_entries([old, new], 10, today=date(2027, 1, 1))
    assert top[1]["p"] == "2026-12-31" and len(top[1]["f"]) == 2
    pool = weekly_fact_pool([top], today=date(2027, 1, 1))
    assert {("৩২" in e["fact"], e["published"], e["year"]) for e in pool} == {(True, "2026-12-31", "2026"), (False, "2026-12-28", "2026")}


# ------------------------------------------------------------------ sentences that lean on a cut one
def test_a_sentence_that_leaned_on_a_cut_one_goes_with_it(profile):
    """The summary of 12-08 opened with "এতে ৪.৫৯ কোটি সক্রিয় সংযোগ ...": the
    sentence before it had a figure the source doesn't have."""
    raw = raw_note([EXPORTS, LOANS], what_happened="রপ্তানি ৪ বিলিয়ন ডলারে পৌঁছেছে। আমদানি ৯ বিলিয়ন ডলার। এতে ঘাটতি বেড়েছে। ঋণ ১৮.৫৬ লাখ কোটি টাকা।")
    assert validate(raw, profile)["what_happened"] == "রপ্তানি ৪ বিলিয়ন ডলারে পৌঁছেছে। ঋণ ১৮.৫৬ লাখ কোটি টাকা।"
    # The letter with a dot below has two spellings, and "এ নিয়ে" holds one.
    for opening in ("এ নি\u09af\u09bcে", "এ নি\u09dfে", "তবে", "তাদের"):
        raw["what_happened"] = f"আমদানি ৯ বিলিয়ন ডলার। {opening} উদ্বেগ আছে। রপ্তানি ৪ বিলিয়ন ডলার।"
        assert validate(raw, profile)["what_happened"] == "রপ্তানি ৪ বিলিয়ন ডলার।", opening
    # Nothing was cut before it: it stays. Nor does a word that only begins like one count.
    raw["what_happened"] = "রপ্তানি ৪ বিলিয়ন ডলার। এতে আয় বেড়েছে।"
    assert validate(raw, profile)["what_happened"] == raw["what_happened"]
    raw["what_happened"] = "আমদানি ৯ বিলিয়ন ডলার। তারাপুর বন্দরে রপ্তানি বেড়েছে।"
    assert validate(raw, profile)["what_happened"] == "তারাপুর বন্দরে রপ্তানি বেড়েছে।"
    # In the exam angle "this" means the story itself.
    raw["why_it_matters"] = "আমদানি ৯ বিলিয়ন ডলার। এটি বাণিজ্য ভারসাম্যের প্রশ্ন।"
    assert validate(raw, profile)["why_it_matters"] == "এটি বাণিজ্য ভারসাম্যের প্রশ্ন।"


def test_two_proven_facts_stand_in_for_a_summary_that_was_cut_away(profile):
    lost = "আমদানি ৯ বিলিয়ন ডলার। এতে ঘাটতি বেড়েছে।"
    note = validate(raw_note([EXPORTS, LOANS, PHARMA], what_happened=lost), profile)
    assert note["what_happened"] == " ".join(f"{f['fact'].rstrip('। ')}।" for f in note["key_facts"][:2])
    with pytest.raises(AnalysisRejected, match="Summary"):  # one fact is no story
        validate(raw_note([EXPORTS], what_happened=lost), profile)


def test_a_long_post_of_a_speaker_is_not_cut_in_the_middle(profile):
    who = "তানজিম আলমগীর, ইউসিবি ইনভেস্টমেন্ট লিমিটেডের ব্যবস্থাপনা পরিচালক, প্রধান নির্বাহী কর্মকর্তা ও সমিতির সভাপতি"
    assert 100 < len(who) < 140
    claim = {"claim": "রপ্তানি আয় আরও বাড়বে", "attributed_to": who, "evidence": "merchandise exports rose to $4 billion"}
    assert validate(raw_note([EXPORTS, LOANS], attributed_claims=[claim]), profile)["attributed_claims"][0]["attributed_to"] == who
