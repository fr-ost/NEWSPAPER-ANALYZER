"""Weekly revision: one entry per storyline (thread), subject quotas, facts
cleaned when read, each GK line once. The fixture is modelled on the digests of
2026-11-28..12-03 (the revision of Friday 2026-12-04)."""

from __future__ import annotations

import hashlib
from datetime import date

from app.config import RevisionConfig, load_settings
from app.render import render_pdf_html
from app.revision import (
    PER_SUBJECT,
    digest_links,
    digest_story,
    render_monthly_pdf_html,
    render_weekly,
    top_entries,
    weekly_fact_pool,
    weekly_facts,
    weekly_threads,
)
from app.scoring import EventMatcher, event_signature

from .conftest import NOW, FakeTelegram

TODAY = date(2026, 12, 4)
FIRST = date(2026, 11, 28)


def entry(day, h, topic, subject, score, hook="", facts=(), gk=(), **keys):
    """(date, digest) as record_digest stores it; ``keys`` are eid/fu/pr."""
    s = {
        "h": h, "topic": topic, "subject": subject, "score": score, "f": list(facts),
        "g": [g[0] for g in gk], "gq": [list(g[1:]) for g in gk], "q": "",
        "u": "https://example.com/" + hashlib.sha256(h.encode("utf-8")).hexdigest()[:8], "src": "X",
    }
    if hook:
        s["hook"] = hook
    s.update(keys)
    return (day, s)


ICJ_GK = ("আন্তর্জাতিক বিচার আদালত (ICJ) জাতিসংঘের প্রধান বিচারিক অঙ্গ।", "জাতিসংঘের প্রধান বিচারিক অঙ্গ কোনটি?", "আন্তর্জাতিক বিচার আদালত", "International Court of Justice")
ICJ_GK_AGAIN = ("আন্তর্জাতিক বিচার আদালত জাতিসংঘের প্রধান বিচারিক অঙ্গ।", "জাতিসংঘের প্রধান বিচারিক অঙ্গের নাম কী?", "আন্তর্জাতিক বিচার আদালত", "International Court of Justice")
BB_GK = ("বাংলাদেশ ব্যাংক ১৯৭২ সালে প্রতিষ্ঠিত হয়।", "বাংলাদেশ ব্যাংক কবে প্রতিষ্ঠিত হয়?", "১৯৭২", "1972")
BB_GK_LONGER = ("বাংলাদেশ ব্যাংক দেশের কেন্দ্রীয় ব্যাংক হিসেবে ১৯৭২ সালে প্রতিষ্ঠিত হয়।", "বাংলাদেশ ব্যাংক কোন সালে প্রতিষ্ঠিত হয়?", "১৯৭২", "1972")
ART22_GK = ("বাংলাদেশের সংবিধানের ২২ অনুচ্ছেদে নির্বাহী বিভাগ থেকে বিচার বিভাগের পৃথক্‌করণের কথা বলা হয়েছে।",
            "সংবিধানের কোন অনুচ্ছেদে বিচার বিভাগের পৃথক্‌করণের কথা বলা হয়েছে?", "২২", "22")

EC, IA, SCI, BD, ENV, CG, FP, AW = ("economy", "international_affairs", "science_technology", "bangladesh_affairs",
                                    "environment_climate", "constitution_governance", "foreign_policy_geopolitics",
                                    "awards_reports_indices")

WEEK = [
    entry("2026-11-28", "যুক্তরাষ্ট্র & বাংলাদেশ: নতুন শুল্কের সর্বোচ্চ সীমা ১৮ শতাংশ প্রস্তাব", "trade_us", FP, 80.0,
          "The US proposed an 18 percent ceiling on new tariffs on Bangladeshi goods.",
          ["যুক্তরাষ্ট্র বাংলাদেশি পণ্যে নতুন শুল্কের সর্বোচ্চ সীমা ১৮ শতাংশ প্রস্তাব করেছে।"], eid="ev_tariff"),
    entry("2026-11-28", "বাংলাদেশে নিজস্ব নেটওয়ার্ক অবকাঠামো গড়তে চায় Meta", "ict", SCI, 76.0,
          "Meta plans its own network infrastructure in Bangladesh.", ["Meta বাংলাদেশে নিজস্ব নেটওয়ার্ক অবকাঠামো গড়তে চায়।"], eid="ev_meta"),
    entry("2026-11-28", "নগদ ডলার বিক্রিতে সর্বোচ্চ হার বেঁধে দিল বাংলাদেশ ব্যাংক", "bank", EC, 70.0,
          "Bangladesh Bank capped the rate banks may charge for cash dollars.",
          ["নগদ ডলার বিক্রিতে সর্বোচ্চ হার বেঁধে দিয়েছে বাংলাদেশ ব্যাংক।"], [BB_GK_LONGER], eid="ev_cashusd"),
    entry("2026-11-29", "জাতিসংঘের সতর্কতা: বিশ্বে ১৬টি ক্ষুধা-কেন্দ্রে খাদ্যসংকট আরও খারাপ হতে পারে", "hunger", IA, 78.5,
          "UN agencies warned that acute hunger could worsen in 16 hotspots.",
          ["আগামী ছয় মাসে বিশ্বের ১৬টি ক্ষুধা-কেন্দ্রে তীব্র খাদ্যসংকট আরও খারাপ হওয়ার আশঙ্কা রয়েছে।",
           "প্রতিবেদনটি জাতিসংঘের খাদ্য ও কৃষি সংস্থা (FAO) এবং বিশ্ব খাদ্য কর্মসূচি (WFP) প্রকাশ করেছে।"], eid="ev_hotspots"),
    entry("2026-11-29", "হামে মৃত্যুহার রেকর্ড কম, তবে যুক্তরাষ্ট্র- মেক্সিকো- বলিভিয়া নির্মূলের মর্যাদা হারাল", "health", SCI, 78.5,
          "WHO said measles deaths fell to a historic low while the United States, Mexico and Bolivia lost elimination status.",
          ["২০২৫ সালে আনুমানিক ৭২,০০০ মানুষ হামে মারা গেছে, যা ২০০০ সালের তুলনায় ৯১ শতাংশ কম।",
           "বলিভিয়া, মেক্সিকো এবং যুক্তরাষ্ট্র হামের নির্মূলের মর্যাদা হারিয়েছে।"], eid="ev_measles"),
    entry("2026-11-29", "ভিক্টোরিয়ায় লেবার পার্টির ১২ বছরের শাসনের অবসান", "govts", IA, 69.5,
          "Labor's 12-year rule ended in Victoria state, Australia.",
          ["ভিক্টোরিয়া রাজ্যে লেবার পার্টির টানা ১২ বছরের শাসনের অবসান ঘটেছে।"], eid="ev_vic1"),
    entry("2026-11-30", "ভিক্টোরিয়ায় লিবারেল-ন্যাশনাল জোটের জয়, নতুন প্রিমিয়ার জেস উইলসন", "govts", IA, 67.5,
          "Australia's governing Labor party lost power in Victoria state, ending 12 years in office there.",
          ["উইলসন ভিক্টোরিয়ার প্রথম লিবারেল নারী প্রিমিয়ার হবেন।"], eid="ev_vic2"),
    entry("2026-11-30", "রাজধানীতে হুপিং কাশি শনাক্ত", "health", SCI, 76.0,
          "Whooping cough has reappeared in Bangladesh, with five cases identified in the capital.",
          ["বাংলাদেশে হুপিং কাশির টিকা দেওয়া হচ্ছে ১৯৭৯ সাল থেকে।", "২০২৩ সালের মূল্যায়নে পেন্টাভ্যালেন্ট টিকার তৃতীয় ডোজ পেয়েছে ৯১ শতাংশ শিশু।"],
          eid="ev_pertussis"),
    entry("2026-11-30", "ছয় রাষ্ট্রায়ত্ত ব্যাংকের খেলাপি ঋণের বড় অংশ শীর্ষ ২০ খেলাপির হাতে", "bank", EC, 82.0,
          "Nearly 60 percent of bad loans in six state banks are held by the top 20 defaulters at each bank.",
          ["ছয় রাষ্ট্রায়ত্ত বাণিজ্যিক ব্যাংকের খেলাপি ঋণের প্রায় ৬০ শতাংশ প্রতিটি ব্যাংকের শীর্ষ ২০ খেলাপির কাছে কেন্দ্রীভূত।",
           "সবচেয়ে বেশি ঘনত্ব ঝুঁকি ছিল Janata Bank-এ; এর শীর্ষ ২০ খেলাপির দায় Tk 58,643 কোটি, যা মোট খেলাপি ঋণের 77 percent।"],
          [BB_GK], eid="ev_top20"),
    entry("2026-12-01", "নির্বাহী ম্যাজিস্ট্রেটকে গ্রেপ্তারের ক্ষমতা দিল সরকার", "judiciary", CG, 85.5,
          "The government gave executive magistrates powers to take cognisance of offences and order arrests for one year.",
          ["সরকার নির্বাহী ম্যাজিস্ট্রেটদের এক বছরের জন্য অপরাধ আমলে নেওয়া, গ্রেপ্তার ও গ্রেপ্তারি পরোয়ানা জারির ক্ষমতা দিয়েছে।",
           "নোটিফিকেশনটি তাৎক্ষণিকভাবে কার্যকর হবে এবং এক বছর বলবৎ থাকবে।"], [ART22_GK], eid="ev_mag", pr=9.0),
    entry("2026-12-01", "ছয় রাষ্ট্রায়ত্ত ব্যাংকে রফতানি বিল বকেয়া বেড়েছে", "bank", EC, 75.0,
          "Overdue export bills increased at six state-owned banks, and five were in the critically distressed zone.",
          ["ছয়টি রাষ্ট্রায়ত্ত ব্যাংকে বকেয়া রফতানি বিলের অনুপাত বেড়েছে।", "ব্যাংকিং খাতে মোট বকেয়া রফতানি বিল প্রায় ১ বিলিয়ন ডলার।"],
          eid="ev_exportbills"),
    entry("2026-12-01", "কপ৩১ থেকে বাংলাদেশের জন্য ৬ কোটি ২৯ লাখ ডলারের অনুদান প্রতিশ্রুতি", "climate", ENV, 80.5,
          "Bangladesh secured pledges of $62.9 million in climate grants at COP31.",
          ["COP31-এ বাংলাদেশের জন্য ৬ কোটি ২৯ লাখ ডলারের অনুদান প্রতিশ্রুতি পাওয়া গেছে।"], eid="ev_cop_grant"),
    entry("2026-12-02", "নির্বাহী ম্যাজিস্ট্রেটদের অতিরিক্ত ক্ষমতা নিয়ে টিআইবির আপত্তি", "judiciary", CG, 78.5,
          "TIB objected to giving executive magistrates powers of arrest, citing separation of the judiciary.",
          ["টিআইবি অবিলম্বে সংশ্লিষ্ট প্রজ্ঞাপন প্রত্যাহারের দাবি জানিয়েছে।",
           "সংবিধানের ২২ ও ১১৬ (ক) অনুচ্ছেদে বিচার বিভাগের পৃথক্‌করণ ও স্বাধীনতার নীতি প্রতিফলিত হয়েছে।"],
          [ART22_GK], eid="ev_tib", fu="ev_mag"),
    entry("2026-12-02", "মানব উন্নয়ন সূচকে বাংলাদেশের অবস্থান ১৩৪তম", "indices", AW, 87.0,
          "Bangladesh ranked 134th in the UNDP Human Development Index.",
          ["মানব উন্নয়ন সূচকে বাংলাদেশের অবস্থান ১৩৪তম।", "প্রতিবেদনটি আজকের সংবাদ সম্মেলনে প্রকাশ করা হয়।",
           "Human Development Report 2026 published by UNDP in New York."], [ICJ_GK], eid="ev_hdi"),
    entry("2026-12-02", "গাবতলী–নারায়ণগঞ্জ মেট্রোরেল লাইন-২: ব্যয় ৬১ হাজার কোটি টাকা, ঋণদাতা খুঁজছে সরকার", "mega", BD, 81.5,
          "The government seeks lenders for the Tk 61,000 crore Gabtoli-Narayanganj MRT Line-2.",
          ["মেট্রোরেল লাইন-২ এর ব্যয় ধরা হয়েছে ৬১ হাজার কোটি টাকা।"], eid="ev_mrt2"),
    entry("2026-12-02", "আফগানিস্তানে খাদ্যসহায়তা কমায় ক্ষুধা সংকট তীব্র", "hunger", IA, 79.0,
          "Afghanistan's aid cuts have left many families hungry, highlighting a worsening humanitarian crisis.",
          ["WFP-র হিসাবে তীব্র খাদ্যাভাবে থাকা মানুষকে খাওয়াতে ৯৭০ মিলিয়ন ডলার প্রয়োজন।",
           "এপ্রিলের মধ্যে ১৯ মিলিয়নেরও বেশি আফগান তীব্র খাদ্য অনিরাপত্তার মুখে পড়তে পারে।"], [ICJ_GK_AGAIN], eid="ev_afghan"),
    entry("2026-12-02", "নভেম্বরে রেমিট্যান্স তিন মাসের সর্বোচ্চে পৌঁছাল", "macro", EC, 78.0,
          "Bangladesh remittance inflow through banks reached $2.94 billion in November, a three-month high.",
          ["নভেম্বরে রেমিট্যান্স প্রবাহ ২.৯৪ বিলিয়ন ডলারে উঠেছে, যা তিন মাসের সর্বোচ্চ।"], eid="ev_remit"),
    entry("2026-12-03", "এক বছর নির্বাহী ম্যাজিস্ট্রেটকে গ্রেপ্তার-সংক্রান্ত ক্ষমতা দিয়ে সরকারে জারি আদেশে হাইকোর্ট স্থগিতাদেশ", "judiciary", CG, 82.0,
          "The High Court stayed the order giving executive magistrates arrest powers.",
          ["হাইকোর্ট সরকারকে নির্বাহী ম্যাজিস্ট্রেটদের জন্য জারি করা আদেশটি স্থগিত করেছে।", "আদেশটি ৩০ নভেম্বর ২০২৬ জারি করা হয়েছিল।",
           "আদেশ জারির পর বিক্ষোভে ২ জন নিহত হন।"], eid="ev_stay", fu="ev_mag"),
    entry("2026-12-03", "নভেম্বরে বাংলাদেশের রপ্তানি প্রায় ৩ শতাংশ বেড়েছে", "trade", EC, 76.0,
          "Bangladesh merchandise exports rose nearly 3 percent year-on-year to $4 billion in November.",
          ["নভেম্বরে বাংলাদেশের পণ্য রপ্তানি বছরওয়ারি প্রায় ৩ শতাংশ বেড়ে ৪ বিলিয়ন ডলারে পৌঁছায়।"], eid="ev_exports"),
    entry("2026-12-03", "ইয়েমেনে যুদ্ধ ফের শুরু হওয়ায় খাদ্যসংকট ও বাস্তুচ্যুতি রেকর্ড পর্যায়ে", "hunger", IA, 79.0,
          "Renewed war in Yemen pushed hunger and displacement to record levels.",
          ["ইয়েমেনে খাদ্যসংকট ও বাস্তুচ্যুতি রেকর্ড পর্যায়ে পৌঁছেছে।"], eid="ev_yemen"),
    entry("2026-12-03", "ডিএসইতে শেয়ার নিষ্পত্তি এক দিনে করার সিদ্ধান্ত", "bank", EC, 72.5,
          "The Dhaka Stock Exchange will settle share trades in one day.", ["ডিএসইতে শেয়ার লেনদেন নিষ্পত্তি হবে এক দিনে।"], eid="ev_dse"),
]


def thread_of(threads, start):
    """The thread of the one story whose headline starts with ``start``."""
    found = [t for t in threads for _d, s, _p in t.members if s["h"].startswith(start)]
    assert len(found) == 1, start
    return found[0]


def together(threads, a, b):
    return thread_of(threads, a) is thread_of(threads, b)


def without_keys(entries):
    """The same digests as saved before they kept thread keys."""
    return [(day, {k: v for k, v in s.items() if k not in ("eid", "fu", "pr", "hook")}) for day, s in entries]


# ------------------------------------------------------------------ digest keys


def test_digest_story_keeps_the_thread_keys_when_known():
    note = {"headline_bn": "শিরোনাম", "key_facts": [{"fact": "সংসদে বিল পাস হয়েছে ২০২৬ সালে।", "prelims": True}], "score": 80,
            "followup_of": {"event_id": "ev_old", "date": "2026-12-01", "headline": "আগের খবর"}}
    story = {"event_id": "ev_new", "analysis": note, "priority": 8.0, "hook": "word " * 60, "primary_url": "u", "primary_source": "s"}
    d = digest_story(story)
    assert (d["eid"], d["fu"], d["pr"]) == ("ev_new", "ev_old", 8.0)
    assert len(d["hook"]) <= 160 and d["hook"].endswith("word")
    # The screening record wins over the analysis copy; a bare id works too.
    assert digest_story({**story, "followup_of": {"event_id": "ev_screened"}})["fu"] == "ev_screened"
    # Nothing known, nothing stored: the digest looks as it did before.
    bare = digest_story({"analysis": {**note, "followup_of": None}})
    assert not {"eid", "fu", "pr", "hook"} & bare.keys()


def test_a_delivered_followup_keeps_its_parent_in_the_digest(make_pipeline):
    make_pipeline(telegram=FakeTelegram()).run(now=NOW)
    pipe = make_pipeline(telegram=FakeTelegram())
    pipe.state = pipe.store.load()
    sent = [e for e in pipe.state["events"].values() if e["status"] == "included"]
    sent[1]["screening"]["followup_of"] = {"event_id": sent[0]["event_id"], "date": "2026-10-22", "headline": "আগের খবর"}
    d = digest_story(pipe._story_for_event(sent[1]))
    assert d["eid"] == sent[1]["event_id"] and d["fu"] == sent[0]["event_id"] and "pr" in d and d["hook"]
    stored = pipe.state["digest"]["2026-10-23"]["stories"]
    assert stored and all(s.get("eid") for s in stored)


# ------------------------------------------------------------------ threads


def test_one_event_id_is_one_thread():
    entries = [*WEEK, entry("2026-12-03", "মানব উন্নয়ন প্রতিবেদন নিয়ে সরকারের প্রতিক্রিয়া", "indices_bd", AW, 70.0, eid="ev_hdi")]
    threads = weekly_threads(entries)
    thread = thread_of(threads, "মানব উন্নয়ন প্রতিবেদন")
    assert thread.id == "ev_hdi" and len(thread.members) == 2 and together(threads, "মানব উন্নয়ন সূচকে", "মানব উন্নয়ন প্রতিবেদন")
    assert thread.days == ["2026-12-02", "2026-12-03"] and thread.score == 87.0 + 2


def test_a_followup_chain_is_one_thread_even_through_a_story_outside_the_week():
    threads = weekly_threads(WEEK)
    thread = thread_of(threads, "নির্বাহী ম্যাজিস্ট্রেটকে")
    assert [s["eid"] for _d, s, _p in thread.members] == ["ev_mag", "ev_tib", "ev_stay"] and thread.id == "ev_mag"
    assert thread.score == 85.5 + 4 and thread.subject == CG and thread.priority == 9.0
    # ev_c follows ev_b (reported before the window), which follows ev_a.
    a = entry("2026-11-28", "পদ্মা সেতুতে রেল চলাচলের তারিখ ঘোষণা", "rail", BD, 70.0, eid="ev_a")
    c = entry("2026-12-03", "উদ্বোধনের পর প্রথম সপ্তাহের যাত্রী সংখ্যা প্রকাশ", "rail", BD, 71.0, eid="ev_c", fu="ev_b")
    entries = [*WEEK, a, c]
    assert not together(weekly_threads(entries), "পদ্মা সেতুতে", "উদ্বোধনের পর")
    links = {"stories": {}, "parents": {"ev_c": "ev_b", "ev_b": "ev_a"}}
    assert together(weekly_threads(entries, links), "পদ্মা সেতুতে", "উদ্বোধনের পর")


def test_a_shared_figure_or_headline_acronym_joins_stories_on_one_topic():
    npl_bn = entry("2026-11-29", "ব্যাংক খাতে খেলাপি ঋণ সোয়া ৬ লাখ কোটি টাকা ছাড়াল", "bank", EC, 88.0,
                   "Defaulted loans topped Tk 6.27 lakh crore at end-September.",
                   ["সেপ্টেম্বর শেষে ব্যাংক খাতের মোট খেলাপি ঋণ দাঁড়িয়েছে ৬ লাখ ২৭ হাজার ৪০৪ কোটি টাকা।"])
    npl_en = entry("2026-11-30", "রিলিফ সত্ত্বেও খেলাপি ঋণ কমেনি; নতুন সীমার পরিকল্পনা", "bank", EC, 82.0,
                   "Despite relief measures, NPLs kept rising.", ["সেপ্টেম্বর শেষে নন-পারফর্মিং লোন বেড়ে Tk 6,27,400 crore হয়েছে।"])
    deficit = entry("2026-12-01", "রাজস্ব আদায়ের নতুন হিসাব প্রকাশ", "budget", EC, 70.0, facts=["হিসাবের অঙ্ক ৬ লাখ ২৭ হাজার ৪০৪ কোটি টাকা।"])
    cop_talks = entry("2026-11-28", "COP31-এ জীবাশ্ম জ্বালানি নিয়ে কঠোর চুক্তির দাবি", "climate_talks", ENV, 78.0,
                      facts=["জাতিসংঘ জলবায়ু সম্মেলনের সিদ্ধান্ত সাধারণত ঐকমত্যে গৃহীত হয়।"])
    cop_end = entry("2026-11-30", "জলবায়ু সম্মেলন চুক্তি ছাড়াই শেষ", "climate_talks", ENV, 79.0, facts=["COP31 কোনো জলবায়ু চুক্তি ছাড়াই শেষ হয়েছে।"])
    threads = weekly_threads([*WEEK, npl_bn, npl_en, deficit, cop_talks, cop_end])
    assert together(threads, "ব্যাংক খাতে খেলাপি", "রিলিফ সত্ত্বেও")  # 627404 and 6,27,400: 6.27e5 at 3 significant figures
    assert not together(threads, "ব্যাংক খাতে খেলাপি", "রাজস্ব আদায়ের")  # the same figure on another topic
    assert together(threads, "COP31-এ জীবাশ্ম", "জলবায়ু সম্মেলন চুক্তি")


def test_unrelated_stories_on_one_topic_stay_apart():
    threads = weekly_threads(WEEK)
    # Two policies on the six state banks (same topic, "ছয় রাষ্ট্রায়ত্ত", "six").
    assert not together(threads, "ছয় রাষ্ট্রায়ত্ত ব্যাংকের খেলাপি", "ছয় রাষ্ট্রায়ত্ত ব্যাংকে রফতানি")
    assert not together(threads, "নগদ ডলার", "ডিএসইতে")
    # Measles and whooping cough share only a whole percentage (৯১ শতাংশ).
    assert not together(threads, "হামে মৃত্যুহার", "রাজধানীতে হুপিং")
    # Hunger hotspots and Afghanistan share WFP, named only in their facts.
    assert not together(threads, "জাতিসংঘের সতর্কতা", "আফগানিস্তানে")
    assert not together(threads, "জাতিসংঘের সতর্কতা", "ইয়েমেনে যুদ্ধ")
    # Remittances and exports: "নভেম্বরে"/"November" and "billion" are one
    # word in two languages, not three rare words (the combined signature said so).
    assert not together(threads, "নভেম্বরে রেমিট্যান্স", "নভেম্বরে বাংলাদেশের")
    signatures = [event_signature(s["h"], s["hook"]) for _d, s in WEEK]
    remit, exports = (next(sig for sig, (_d, s) in zip(signatures, WEEK) if s["eid"] == eid) for eid in ("ev_remit", "ev_exports"))
    assert EventMatcher(signatures).same(remit, exports)
    # Two reports of one election (hooks share labor, 12, victoria, australia).
    assert together(threads, "ভিক্টোরিয়ায় লেবার", "ভিক্টোরিয়ায় লিবারেল")
    assert len(threads) == len(WEEK) - 3


# ------------------------------------------------------------------ picking


def lone(i, subject, score, day="2026-12-01"):
    """A storyline sharing nothing with the others."""
    return entry(day, f"Story{chr(65 + i)}q Item{chr(65 + i)}z", f"topic{i}", subject, score)


def test_subject_quota_and_reserved_slots():
    entries = [lone(i, EC, 95 - i) for i in range(5)]  # five strong economy storylines
    entries += [lone(5 + i, s, 90 - i / 2) for i, s in enumerate((IA, IA, CG, CG, FP, FP, AW, AW))]
    entries += [lone(13 + i, s, 85 - i / 2) for i, s in enumerate(("", "unknown", None))]
    entries += [lone(16, SCI, 72, "2026-11-28"), lone(17, ENV, 65, "2026-11-29"), lone(18, BD, 71, "2026-11-30")]
    # Ten storylines outscore science and Bangladesh affairs; their reserved
    # slots (best thread scoring 70 or more) still take two of the ten.
    top = top_entries(entries, 10, today=TODAY)
    subjects = [s["subject"] for _d, s in top]
    assert len(top) == 10 and SCI in subjects and BD in subjects and AW not in subjects
    assert ENV not in subjects  # 65: no reserved slot
    assert [d for d, _s in top] == sorted(d for d, _s in top)  # shown in date order
    # With room for 16, the caps keep out three economy storylines and the
    # third of unknown subject (one bucket); environment comes in on score.
    subjects = [s["subject"] for _d, s in top_entries(entries, 16, today=TODAY)]
    assert subjects.count(EC) == PER_SUBJECT == 2 and subjects.count(AW) == 2 and ENV in subjects
    assert sum(s not in (EC, IA, CG, FP, AW, SCI, ENV, BD) for s in subjects) == 2
    assert len(subjects) == 15


def test_a_storyline_with_a_story_on_a_reserved_subject_takes_its_slot():
    entries = [lone(i, s, 95 - i) for i, s in enumerate((EC, EC, IA, IA, CG, CG, FP, FP, AW, AW))]
    entries += [entry("2026-11-29", "জলবায়ু তহবিল নিয়ে আলোচনা শুরু", "cop", IA, 75.0, eid="ev_x"),
                entry("2026-11-30", "জলবায়ু তহবিলে নতুন প্রতিশ্রুতি", "cop2", ENV, 70.0, eid="ev_y", fu="ev_x")]
    top = top_entries(entries, 10, today=TODAY)
    cop = [s for _d, s in top if s["thread"] == "ev_x"]
    assert len(cop) == 1 and cop[0]["subject"] == ENV and cop[0]["score"] == 77.0  # 75 + one more day


def test_weekly_stories_is_ten():
    assert RevisionConfig().weekly_stories == 10
    assert load_settings(env={}).revision.weekly_stories == 10


# ------------------------------------------------------------------ facts and GK


def test_weekly_facts_drop_relative_time_casualties_and_english_leftovers():
    kept = ["আজীবন সম্মাননা পেলেন দেশের তিন প্রবীণ শিল্পী।", "সংসদে বাজেট পাস হয় ২০২৬ সালের ৩০ জুন।", "নতুন করদাতাদের রিটার্ন জমার deadline ৩০ জুন ২০২৬ পর্যন্ত বাড়ানো হয়েছে।",
            "অব্যাহত মূল্যস্ফীতিতে নীতি সুদহার ১০ শতাংশ রাখা হয়েছে।"]
    dropped = [
        "বৈঠক হবে আজ", "আজকের বৈঠকে বাজেট অনুমোদিত হয়।", "গতকাল বাজেট পাস হয়।", "বাজেট আগামীকাল পাস হবে।", "সংসদ এই সপ্তাহে বসবে।",
        "চলতি সপ্তাহে সংসদ বসবে।", "তিনটি দেশ এই মাসে মর্যাদা হারিয়েছে।", "সংসদ this month বসবে।", "সংসদ today বসে।", "বিল yesterday পাস হয়।", "ভোট tomorrow হবে।", "ভাষণ tonight হবে।",
        "সংসদ this week বসবে।", "হামলায় ৩০ জন নিহত হন।", "সংঘর্ষে ৫০ জন আহত হন।", "দুর্ঘটনায় 10 জন killed হন।",
        "সংঘর্ষে 20 জন injured হন।", "আগুনে 5 জন dead।", "NPL বেড়ে Tk 6,27,400 crore হয়েছে।", "তিনি পদত্যাগ করেছেন।",
    ]
    assert weekly_facts(kept + dropped) == kept
    assert weekly_facts(None) == [] and weekly_facts([1, None, "সংসদ ১৯৭২ সালে গঠিত হয়।"]) == ["সংসদ ১৯৭২ সালে গঠিত হয়।"]


def test_end_to_end_weekly_from_the_week():
    top = top_entries(WEEK, 10, today=TODAY)
    assert len(top) == 10
    subjects = [s["subject"] for _d, s in top]
    assert max(subjects.count(x) for x in set(subjects)) <= 2 and {SCI, ENV, BD} <= set(subjects)
    assert [d for d, _s in top] == sorted(d for d, _s in top)
    by_thread = {s["thread"]: (d, s) for d, s in top}
    # The magistrates' storyline: newest headline and date, facts newest first.
    day, mag = by_thread["ev_mag"]
    assert day == "2026-12-03" and mag["h"].startswith("এক বছর নির্বাহী") and mag["days"] == 3 and mag["since"] == "2026-12-01"
    assert mag["f"] == ["হাইকোর্ট সরকারকে নির্বাহী ম্যাজিস্ট্রেটদের জন্য জারি করা আদেশটি স্থগিত করেছে।",
                        "আদেশটি ৩০ নভেম্বর ২০২৬ জারি করা হয়েছিল।", "টিআইবি অবিলম্বে সংশ্লিষ্ট প্রজ্ঞাপন প্রত্যাহারের দাবি জানিয়েছে।"]
    assert mag["u"] == WEEK[17][1]["u"] and mag["g"] == [ART22_GK[0]] and mag["score"] == 89.5
    # The HDI entry lost its relative-time and English facts.
    assert by_thread["ev_hdi"][1]["f"] == ["মানব উন্নয়ন সূচকে বাংলাদেশের অবস্থান ১৩৪তম।"]
    pool = weekly_fact_pool(top, today=TODAY)
    assert {f["event_id"] for f in pool} <= set(by_thread) and {f["event_id"] for f in pool if "ম্যাজিস্ট্রেট" in f["story"]} == {"ev_mag"}
    mcq = {"question": "মানব উন্নয়ন সূচকে বাংলাদেশের অবস্থান কত?", "options": ["১২৯তম", "১৩৪তম", "১৩৯তম", "১৪৪তম"], "answer_index": 1,
           "explanation": "মানব উন্নয়ন সূচকে বাংলাদেশের অবস্থান ১৩৪তম।", "source_name": "X", "source_url": "https://example.com/x"}
    sections = render_weekly(top, FIRST, TODAY, [mcq])
    text = "\n".join(sections)
    assert len(sections) == 12 and all(len(s) < 4096 for s in sections)
    assert sections[0].startswith("📅 <b>সাপ্তাহিক রিভিশন</b> — ২৮ নভেম্বর ২০২৬ থেকে ৪ ডিসেম্বর ২০২৬")
    assert "<b>১০. " in text and "(৩ ডিসেম্বর ২০২৬ · ৩ দিনের খবর)" in text and "যুক্তরাষ্ট্র &amp; বাংলাদেশ" in text
    assert "নিহত" not in text and "আজকের" not in text and "Human Development Report" not in text
    # One GK line once: the ICJ line came with two storylines.
    assert text.count("জাতিসংঘের প্রধান বিচারিক অঙ্গ") == 1
    assert "🧠 সাপ্তাহিক অনুশীলনী (১টি MCQ)" in text and "<tg-spoiler>(খ) ১৩৪তম</tg-spoiler>" in text
    # The PDF pages show the same.
    pdf = render_pdf_html(TODAY, [], [], [], [], weekly={"from": FIRST.isoformat(), "to": TODAY.isoformat(), "entries": [list(e) for e in top], "mcqs": []})
    assert "৩ দিনের খবর" in pdf and "আজকের" not in pdf and pdf.count("জাতিসংঘের প্রধান বিচারিক অঙ্গ") == 1


def test_gk_is_shown_once_in_the_whole_revision():
    entries = [
        entry("2026-11-29", "ব্যাংক খাতের সংস্কারে নতুন কমিশন", "bank_reform", EC, 80.0, gk=[BB_GK]),
        entry("2026-11-30", "মুদ্রানীতি ঘোষণা করল কেন্দ্রীয় ব্যাংক", "monetary", EC, 79.0, gk=[BB_GK_LONGER, ICJ_GK]),
        entry("2026-12-01", "রোহিঙ্গা মামলায় শুনানি শেষ", "rohingya", FP, 78.0, gk=[ICJ_GK_AGAIN, ART22_GK]),
    ]
    top = top_entries(entries, 10, today=TODAY)
    shown = [g for _d, s in top for g in s["g"]]
    assert shown == [BB_GK[0], ICJ_GK[0], ART22_GK[0]]  # one per storyline, none repeated
    # Old revision records (two GK per entry, not merged) are deduplicated when shown.
    text = "\n".join(render_weekly(entries, FIRST, TODAY, []))
    assert text.count("প্রতিষ্ঠিত হয়") == 1 and text.count("প্রধান বিচারিক অঙ্গ") == 1 and ART22_GK[0] in text


# ------------------------------------------------------------------ old digests


def test_digests_without_thread_keys_still_work_everywhere():
    old = without_keys(WEEK)
    top = top_entries(old, 10, today=TODAY)
    assert len(top) == 10 and all(s["thread"].startswith("w") for _d, s in top)
    assert render_weekly(top, FIRST, TODAY, []) and weekly_fact_pool(top, today=TODAY) and weekly_fact_pool(old, today=TODAY)
    assert "মাসিক কারেন্ট অ্যাফেয়ার্স" in render_monthly_pdf_html("2026-11", old, "", today=TODAY)
    assert render_pdf_html(TODAY, [], [], [], [], weekly={"from": FIRST.isoformat(), "to": TODAY.isoformat(), "entries": [list(e) for e in old], "mcqs": []})
    # Without its keys the TIB reaction shares too little with the order...
    assert not together(weekly_threads(old), "নির্বাহী ম্যাজিস্ট্রেটকে", "নির্বাহী ম্যাজিস্ট্রেটদের")
    # ...but the delivered editions whose events are still kept restore them.
    state = {"editions": {}, "events": {}}
    for day, s in WEEK:
        state["editions"].setdefault(day, {"status": "delivered", "edition_date": day, "story_event_ids": []})["story_event_ids"].append(s["eid"])
        screening = {"exam_hook": s["hook"], "priority": s.get("pr", 5)}
        if s.get("fu"):
            screening["followup_of"] = {"event_id": s["fu"], "date": "2026-12-01", "headline": "x"}
        state["events"][s["eid"]] = {"analysis": {"headline_bn": s["h"]}, "screening": screening}
    links = digest_links(state)
    assert len(thread_of(weekly_threads(old, links), "নির্বাহী ম্যাজিস্ট্রেটকে").members) == 3
    restored = top_entries(old, 10, today=TODAY, links=links)
    assert [s["thread"] for _d, s in restored] == [s["thread"] for _d, s in top_entries(WEEK, 10, today=TODAY)]
    assert all("eid" not in s for _d, s in old)  # the stored digests are not changed
