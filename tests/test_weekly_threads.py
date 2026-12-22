"""Weekly revision: one entry per storyline (thread), subject quotas, facts
cleaned when read, each GK line and fact once. WEEK is modelled on the digests
of 2026-11-28..12-03 (the revision of Friday 2026-12-04);
fixtures/weekly_digests_2026-11-19_to_12-03.json holds the real digests of
2026-11-19..12-03 (stories only: headline, topic, subject, score, facts, GK
lines and thread keys) for the real windows of the revisions of 11-27 and
12-04 and the windows between."""

from __future__ import annotations

import hashlib
import json
import re
import unicodedata
from collections import Counter
from dataclasses import replace
from datetime import date
from pathlib import Path

import pytest

import app.pipeline
from app.config import RevisionConfig, load_settings
from app.feed import feed_mcq, feed_weekly
from app.questions import check_mcqs
from app.render import render_pdf_html
from app.revision import (
    PER_SUBJECT,
    entries_between,
    _figures,
    _line_key,
    digest_links,
    digest_story,
    record_digest,
    render_monthly_pdf_html,
    render_weekly,
    top_entries,
    weekly_fact_pool,
    weekly_facts,
    weekly_items,
    weekly_threads,
)
from app.scoring import EventMatcher, event_signature
from app.state import StateStore

from .conftest import NOW, FakeTelegram
from .test_engagement import make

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
# (Not Bangladesh Bank 1972: that contested founding year is retracted.)
SEC_GK = ("বাংলাদেশ সিকিউরিটিজ অ্যান্ড এক্সচেঞ্জ কমিশন ১৯৯৩ সালে প্রতিষ্ঠিত হয়।",
          "বাংলাদেশ সিকিউরিটিজ অ্যান্ড এক্সচেঞ্জ কমিশন কবে প্রতিষ্ঠিত হয়?", "১৯৯৩", "1993")
SEC_GK_LONGER = ("বাংলাদেশ সিকিউরিটিজ অ্যান্ড এক্সচেঞ্জ কমিশন পুঁজিবাজারের নিয়ন্ত্রক সংস্থা হিসেবে ১৯৯৩ সালে প্রতিষ্ঠিত হয়।",
                 "বাংলাদেশ সিকিউরিটিজ অ্যান্ড এক্সচেঞ্জ কমিশন কোন সালে প্রতিষ্ঠিত হয়?", "১৯৯৩", "1993")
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
          ["নগদ ডলার বিক্রিতে সর্বোচ্চ হার বেঁধে দিয়েছে বাংলাদেশ ব্যাংক।"], [SEC_GK_LONGER], eid="ev_cashusd"),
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
          [SEC_GK], eid="ev_top20"),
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
    # ("আদেশটি ৩০ নভেম্বর ২০২৬ জারি করা হয়েছিল।" leans on the sentence before it: left out.)
    assert mag["f"] == ["হাইকোর্ট সরকারকে নির্বাহী ম্যাজিস্ট্রেটদের জন্য জারি করা আদেশটি স্থগিত করেছে।",
                        "টিআইবি অবিলম্বে সংশ্লিষ্ট প্রজ্ঞাপন প্রত্যাহারের দাবি জানিয়েছে।",
                        "সংবিধানের ২২ ও ১১৬ (ক) অনুচ্ছেদে বিচার বিভাগের পৃথক্\u200cকরণ ও স্বাধীনতার নীতি প্রতিফলিত হয়েছে।"]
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


def test_the_app_opens_the_story_a_headline_or_a_question_is_from():
    """A storyline's id is its oldest story's: the revision's "শাহজালালের তৃতীয় টার্মিনাল
    আংশিকভাবে চালু হচ্ছে" opened the story of the day before, with another headline."""
    top = top_entries(WEEK, 10, today=TODAY)
    lookup = {"ev_mag": "ev_stay", "ev_hdi": "ev_hdi"}  # by storyline: the story its headline is from
    shown = {i["headline"]: i["story_id"] for i in feed_weekly({"from": FIRST.isoformat(), "entries": [list(e) for e in top]}, TODAY, {})["items"]}
    assert {s["thread"]: shown[s["h"]] for _d, s in top if s["thread"] in lookup} == lookup
    pool = [f for f in weekly_fact_pool(top, today=TODAY) if f["event_id"] == "ev_mag" and f["basis"] == "article"]
    links = {s["eid"]: s["u"] for _d, s in WEEK}
    assert [(f["fact"].split()[0], f["story_id"]) for f in pool] == [("হাইকোর্ট", "ev_stay"), ("টিআইবি", "ev_tib"), ("সংবিধানের", "ev_tib")]
    assert all(f["url"] == links[f["story_id"]] for f in pool)
    raw = {"questions": [{"fact_id": pool[1]["fact_id"], "question": "নির্বাহী ম্যাজিস্ট্রেটদের ক্ষমতা দেওয়ার প্রজ্ঞাপন প্রত্যাহারের দাবি জানিয়েছে কোন সংস্থা?",
                          "options": ["টিআইবি", "সুজন", "আসক", "ব্লাস্ট"], "answer_index": 0, "explanation": "টিআইবি প্রজ্ঞাপনটি প্রত্যাহারের দাবি জানিয়েছে।"}]}
    ((question,), _why) = check_mcqs(raw, pool)
    # Two questions of one storyline still count as two of one story.
    assert question["source_event_id"] == "ev_mag" and question["source_url"] == links["ev_tib"] and feed_mcq(1, question)["story_id"] == "ev_tib"
    # A revision stored before the stories' ids were: the storyline's.
    old = [(d, {k: v for k, v in s.items() if k not in ("eid", "fs")}) for d, s in top]
    assert {f["story_id"] or f["event_id"] for f in weekly_fact_pool(old, today=TODAY) if "ম্যাজিস্ট্রেট" in f["story"]} == {"ev_mag"}
    assert "ev_mag" in {i["story_id"] for i in feed_weekly({"from": FIRST.isoformat(), "entries": old}, TODAY, {})["items"]}


def test_gk_is_shown_once_in_the_whole_revision():
    entries = [
        entry("2026-11-29", "ব্যাংক খাতের সংস্কারে নতুন কমিশন", "bank_reform", EC, 80.0, gk=[SEC_GK]),
        entry("2026-11-30", "মুদ্রানীতি ঘোষণা করল কেন্দ্রীয় ব্যাংক", "monetary", EC, 79.0, gk=[SEC_GK_LONGER, ICJ_GK]),
        entry("2026-12-01", "রোহিঙ্গা মামলায় শুনানি শেষ", "rohingya", FP, 78.0, gk=[ICJ_GK_AGAIN, ART22_GK]),
    ]
    top = top_entries(entries, 10, today=TODAY)
    shown = [g for _d, s in top for g in s["g"]]
    assert shown == [SEC_GK[0], ICJ_GK[0], ART22_GK[0]]  # one per storyline, none repeated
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


# ------------------------------------------------------------------ damaged input never stops the edition


def test_digits_with_two_dots_are_a_date_clause_or_version_not_a_figure():
    for text in ("নির্বাহী আদেশ ৩০.১১.২০২৬ তারিখে জারি করা হয়।", "Licensing Policy 2025-এর clause 7.2.10 উল্লেখ করেছে।", "SDG ৩.৮.১ সূচক",
                 "বার্ড ফ্লুর clade 2.3.4.4b", "সংস্করণ 1.2.3"):
        assert _figures(text) == set(), text
    assert _figures("৬ লাখ ২৭ হাজার ৪০৪ কোটি") == {"6.27e+05"} and _figures("৩৩ দশমিক ৮০ শতাংশ") == {"33.8%"}
    order = entry("2026-12-01", "নির্বাহী ম্যাজিস্ট্রেটকে গ্রেপ্তারের ক্ষমতা দিয়ে আদেশ", "judiciary", CG, 85.5,
                  facts=["নির্বাহী আদেশ ৩০.১১.২০২৬ তারিখে জারি করা হয়।"])
    meta = entry("2026-12-01", "বাংলাদেশে নিজস্ব নেটওয়ার্ক অবকাঠামো গড়তে চায় Meta", "ict", SCI, 76.0,
                 facts=["Meta তার আবেদনে Telecommunications Network and Licensing Policy 2025-এর clause 7.2.10 উল্লেখ করেছে।"])
    top = top_entries([order, meta], 10, today=TODAY)
    assert [s["f"] for _d, s in top] == [["নির্বাহী আদেশ ৩০.১১.২০২৬ তারিখে জারি করা হয়।"], []]  # the English one is a leftover


META = "বাংলাদেশে নিজস্ব নেটওয়ার্ক অবকাঠামো গড়তে চায় Meta"


@pytest.fixture
def friday(full_settings):
    """Every feature on (the weekly revision goes out on Fridays), without the
    channel and the owner's report."""
    return replace(full_settings, telegram=replace(full_settings.telegram, owner_chat_id="", channel_id=""))


def seed_meta_digest(settings, fact):
    """The digest of a 2026-10-21 edition whose one story keeps ``fact``."""
    settings.state_path.parent.mkdir(parents=True, exist_ok=True)
    store = StateStore(settings.state_path)
    state = store.load()
    story = {"event_id": "old0", "primary_url": "https://example.com/0", "primary_source": "The Daily Star",
             "analysis": {"headline_bn": META, "categories": [SCI], "score": 80, "syllabus_label": "তথ্যপ্রযুক্তি", "likely_question": "?",
                          "key_facts": [{"fact": fact, "evidence": "x", "prelims": True}], "static_gk": []}}
    record_digest(state, {"date": "2026-10-21", "edition_date": "2026-10-21"}, [story], 40)
    store.save(state)


@pytest.mark.parametrize("fact", ["Meta তার আবেদনে Telecommunications Network and Licensing Policy 2025-এর clause 7.2.10 উল্লেখ করেছে।",
                                  "নির্বাহী আদেশ ৩০.১১.২০২৬ তারিখে জারি করা হয়।"])
def test_a_dotted_number_in_the_week_does_not_stop_the_friday_edition(friday, fact):
    seed_meta_digest(friday, fact)
    assert json.loads(friday.state_path.read_text(encoding="utf-8"))["digest"]["2026-10-21"]["stories"][0]["f"] == [fact]
    tg = FakeTelegram()
    r = make(friday, tg).run(now=NOW)  # 2026-10-23 is a Friday
    text = "\n".join(t for c, t in tg.sent_to if c == "101")
    assert r.outcome == "delivered" and "সাপ্তাহিক রিভিশন" in text and META in text
    assert not [e for e in r.errors if e.startswith("Weekly revision skipped")]


def test_a_failing_weekly_revision_leaves_out_only_the_revision(friday, monkeypatch):
    def broken(*args, **kwargs):
        raise RuntimeError("boom")

    monkeypatch.setattr(app.pipeline, "top_entries", broken)
    tg = FakeTelegram()
    r = make(friday, tg).run(now=NOW)
    text = "\n".join(t for c, t in tg.sent_to if c == "101")
    assert r.outcome == "delivered" and r.stories and "সাপ্তাহিক রিভিশন" not in text
    assert "Weekly revision skipped: RuntimeError: boom" in r.errors
    edition = json.loads(friday.state_path.read_text(encoding="utf-8"))["editions"]["2026-10-23"]
    assert edition["status"] == "delivered" and "weekly" not in edition


@pytest.mark.parametrize("target", ["render_weekly", "digest_story", "weekly_fact_pool"])
def test_any_weekly_step_failing_leaves_out_only_its_part(friday, monkeypatch, target):
    def broken(*args, **kwargs):
        raise RuntimeError("boom")

    monkeypatch.setattr(app.pipeline, target, broken)
    tg = FakeTelegram()
    r = make(friday, tg).run(now=NOW)
    assert r.outcome == "delivered" and r.stories
    expected = "Weekly MCQs skipped: RuntimeError: boom" if target == "weekly_fact_pool" else "Weekly revision skipped: RuntimeError: boom"
    assert expected in r.errors


def test_damaged_digests_neither_stop_nor_spoil_the_weekly():
    damaged = [
        ("2026-12-02", {"h": "ক্ষতিগ্রস্ত তথ্যের প্রথম খবর", "topic": "odd", "subject": [EC], "score": 99, "f": 5, "g": 5, "gq": 5}),
        ("2026-12-02", {"h": "ক্ষতিগ্রস্ত রেকর্ডের দ্বিতীয় শিরোনাম", "topic": "odd2", "subject": None, "score": 98, "f": {"x": 1}, "g": "GK"}),
        ("2026-12-02", {"topic": "odd", "subject": EC, "score": 97, "f": ["শিরোনাম ছাড়া একটি তথ্য।"]}),  # no headline: left out
        ("2026-12-02", {"h": None, "subject": EC, "score": 96}),
        ("2026-12-02", {"h": "  ", "subject": EC, "score": 95}),
        ("2026-12-02", "not a digest"),
    ]
    top = top_entries([*WEEK, *damaged], 10, today=TODAY)
    assert len(top) == 10 and all(s["h"].strip() and s["f"] for _d, s in top)  # no fact to show: storylines with facts fill it
    # A week too short to fill the revision with facts keeps them, unspoilt.
    top = top_entries([*WEEK[:4], *damaged], 10, today=TODAY)
    odd = [s for _d, s in top if s["h"].startswith("ক্ষতিগ্রস্ত")]
    assert len(odd) == 2 and all(s["h"].strip() for _d, s in top)
    assert all(s["f"] == [] and s["g"] == [] and s["subject"] == "" for s in odd)  # unknown subjects share one bucket
    assert render_weekly(top, FIRST, TODAY, []) and weekly_fact_pool(top, today=TODAY)
    assert weekly_fact_pool(damaged[:2], today=TODAY) == []


def test_a_storyline_without_a_fact_to_show_gives_way_to_one_with_facts():
    """The 12-04 revision would have listed a fee rise (score 80.5) whose two
    facts both lean on the story ("এই ফি ...", "টার্মিনালটি ...") as a bare
    headline with one GK line, over 43 storylines with facts."""
    entries, links = real_window("2026-11-28", "2026-12-03")
    fee = [s for _d, s in entries if "embarkation" in s["h"]]
    assert len(fee) == 1 and fee[0]["f"] and not weekly_facts(fee[0]["f"]) and fee[0]["g"]
    top = top_entries(entries, 10, today=date(2026, 12, 4), links=links)
    assert len(top) == 10 and not any("embarkation" in s["h"] for _d, s in top)
    assert all(facts for _d, _s, facts, _gk in weekly_items(top, date(2026, 12, 4)))
    # Only when too few storylines have facts does one without them come in.
    (alone,) = top_entries([e for e in entries if e[1] is fee[0]], 10, today=date(2026, 12, 4), links=links)
    assert "embarkation" in alone[1]["h"] and alone[1]["f"] == [] and alone[1]["g"]


# ------------------------------------------------------------------ same-event test: real windows


REAL = Path(__file__).parent / "fixtures" / "weekly_digests_2026-11-19_to_12-03.json"


def real_window(first: str, last: str) -> tuple[list[tuple[str, dict]], dict]:
    """The real digests of first..last, oldest first (as entries_between
    reads them), and the links to their events' follow-up parents (the
    parents digest_links finds in the state; the digests have their keys)."""
    data = json.loads(REAL.read_text(encoding="utf-8"))
    entries = [(d["date"], s) for _k, d in sorted(data["digest"].items()) if first <= d["date"] <= last for s in d["stories"]]
    return entries, {"stories": {}, "parents": data["parents"]}


def _nfc(text: str) -> str:
    # The digests spell ড় and য় both ways.
    return " ".join(unicodedata.normalize("NFC", text).split())


def threads_with(threads, start):
    """The threads of the stories whose headline starts with ``start``."""
    found = {id(t): t for t in threads for _d, s, _p in t.members if _nfc(s["h"]).startswith(_nfc(start))}
    assert found, start
    return list(found.values())


def story_thread(threads, start):
    """The thread of the one story whose headline starts with ``start``."""
    found = [t for t in threads for _d, s, _p in t.members if _nfc(s["h"]).startswith(_nfc(start))]
    assert len(found) == 1, start
    return found[0]


def test_hook_words_alone_do_not_join_stories_on_different_topics():
    order = entry("2026-12-01", "প্রকল্প ব্যয় যাচাইয়ে তৃতীয় পক্ষ নিয়োগের নির্দেশ", "planning", BD, 65.5,
                  "The prime minister ordered a third-party review of project costs, the ruling party said.", eid="ev_order")
    vote = entry("2026-12-02", "নিউজিল্যান্ডে জোট সরকার সংখ্যাগরিষ্ঠতা পায়নি", "govts", IA, 70.0,
                 "New Zealand's prime minister fell short of a majority as his party lost seats.", eid="ev_vote")
    # The hooks share three words rare in the week (prime, minister, party), the headlines none.
    assert not together(weekly_threads([*WEEK, order, vote]), "প্রকল্প ব্যয়", "নিউজিল্যান্ডে")
    # On one topic, hooks that share as much are still one event.
    review = entry("2026-12-03", "পর্যালোচনায় খরচ কমানোর সুপারিশ", "planning", BD, 70.0,
                   "A third-party review of project costs ordered by the prime minister recommended cuts.", eid="ev_review")
    assert together(weekly_threads([*WEEK, order, review]), "প্রকল্প ব্যয়", "পর্যালোচনায়")


# Joined before only by generic exam-hook words: a PM's order on project costs
# and New Zealand's election (prime, minister, party), Gaza's lost development
# and AIDS funding (that, warned, decades), US tariffs and the garment wage
# (garment, sector, wage). The two policies on the six state banks share a
# topic and two words on each side: apart here, but joined in the window
# 11-25..12-01 (a known limit; requiring more splits real storylines).
REAL_APART = [
    ("2026-11-22", "2026-11-28", "প্রকল্প ব্যয়ের তৃতীয়", "নিউজিল্যান্ডে লাক্সনের"),
    ("2026-11-19", "2026-11-25", "গাজা যুদ্ধে ৭৭", "এইডস নিয়ন্ত্রণের"),
    ("2026-11-27", "2026-12-03", "যুক্তরাষ্ট্রের নতুন শুল্ক প্রস্তাবে", "গার্মেন্টস শ্রমিকদের ন্যূনতম মজুরি ১৭"),
    ("2026-11-28", "2026-12-03", "ছয় রাষ্ট্রায়ত্ত ব্যাংকের খেলাপি", "ছয় রাষ্ট্রায়ত্ত ব্যাংকে রফতানি"),
]


@pytest.mark.parametrize("first, last, a, b", REAL_APART)
def test_unrelated_stories_stay_apart_in_the_real_windows(first, last, a, b):
    entries, links = real_window(first, last)
    threads = weekly_threads(entries, links)
    assert story_thread(threads, a) is not story_thread(threads, b)


REAL_TOGETHER = [
    ("2026-11-21", "2026-11-27", ["রোহিঙ্গা গণহত্যা নিয়ে UNSC", "রোহিঙ্গা গণহত্যা রায়ে আইসিজের", "মিয়ানমার আইসিজে-র", "রোহিঙ্গা গণহত্যা মামলায় ICJ"]),
    ("2026-11-21", "2026-11-27", ["COP31-এ জীবাশ্ম", "COP31 জলবায়ু আলোচনায়", "COP31 জলবায়ু সম্মেলন চুক্তি", "কপ৩১ জলবায়ু চুক্তিতে", "কপ৩১ জলবায়ু সম্মেলনে"]),
    ("2026-11-21", "2026-11-27", ["একক ঋণগ্রহীতা", "ব্যাংক খাতে খেলাপি ঋণ সোয়া", "রিলিফ সত্ত্বেও"]),
    ("2026-11-21", "2026-11-27", ["হযরত শাহজালাল বিমানবন্দরের থার্ড", "শাহজালাল তৃতীয় টার্মিনাল"]),
    ("2026-11-21", "2026-11-27", ["গার্মেন্টস শ্রমিকদের ন্যূনতম মজুরি ১৭"]),  # reported twice
    ("2026-11-28", "2026-12-03", ["নির্বাহী ম্যাজিস্ট্রেটকে গ্রেপ্তারের", "নির্বাহী ম্যাজিস্ট্রেটদের অতিরিক্ত", "এক বছর নির্বাহী"]),
    ("2026-11-28", "2026-12-03", ["ভিক্টোরিয়ায় লেবার", "ভিক্টোরিয়ায় লিবারেল"]),
]


@pytest.mark.parametrize("first, last, starts", REAL_TOGETHER)
def test_one_storyline_stays_one_thread_in_the_real_windows(first, last, starts):
    entries, links = real_window(first, last)
    threads = weekly_threads(entries, links)
    found = {id(t): t for start in starts for t in threads_with(threads, start)}
    assert len(found) == 1
    members = [s["h"] for _d, s, _p in next(iter(found.values())).members]
    assert sum(_nfc(h).startswith(tuple(_nfc(x) for x in starts)) for h in members) >= 2


# ------------------------------------------------------------------ facts of a merged storyline


def test_an_older_storys_outlook_is_left_out_once_a_newer_story_reports():
    # As in the revision of 11-20: an 11-18 preview said the ICJ "is about to rule", an 11-20 story reported the ruling.
    preview = entry("2026-11-28", "রোহিঙ্গা গণহত্যা মামলায় আইসিজের রায়ের অপেক্ষায় রোহিঙ্গারা", "rohingya", FP, 80.0,
                    facts=["আইসিজে মিয়ানমারের বিরুদ্ধে গাম্বিয়ার আনা মামলায় রায় দিতে যাচ্ছে।", "গাম্বিয়া ২০১৯ সালে মামলাটি দায়ের করে।"], eid="ev_wait")
    ruling = entry("2026-11-30", "রোহিঙ্গা গণহত্যা মামলায় মিয়ানমারের বিরুদ্ধে আইসিজের রায়", "rohingya", FP, 88.0,
                   facts=["আন্তর্জাতিক বিচার আদালত মিয়ানমারকে রোহিঙ্গা গণহত্যার জন্য দায়ী বলে রায় দিয়েছে।"], eid="ev_ruling", fu="ev_wait")
    ((_d, s),) = top_entries([preview, ruling], 10, today=TODAY)
    assert s["f"] == [ruling[1]["f"][0], "গাম্বিয়া ২০১৯ সালে মামলাটি দায়ের করে।"]
    # The magistrates' order "takes effect at once" (12-01); the High Court stayed it on 12-03.
    order = entry("2026-12-01", "নির্বাহী ম্যাজিস্ট্রেটকে গ্রেপ্তারের ক্ষমতা দিল সরকার", "judiciary", CG, 85.5,
                  facts=["নোটিফিকেশনটি তাৎক্ষণিকভাবে কার্যকর হবে এবং এক বছর বলবৎ থাকবে।"], eid="ev_mag")
    stay = entry("2026-12-03", "নির্বাহী ম্যাজিস্ট্রেটদের ক্ষমতা দেওয়ার আদেশে হাইকোর্টের স্থগিতাদেশ", "judiciary", CG, 82.0,
                 facts=["হাইকোর্ট নির্বাহী ম্যাজিস্ট্রেটদের ক্ষমতা দেওয়ার আদেশটি স্থগিত করেছে।"], eid="ev_stay", fu="ev_mag")
    ((_d, s),) = top_entries([order, stay], 10, today=TODAY)
    assert s["f"] == stay[1]["f"]
    # Nothing newer has overtaken a storyline's newest story: its outlook stays.
    ((_d, s),) = top_entries([preview], 10, today=TODAY)
    assert s["f"] == preview[1]["f"]


def test_a_reserved_subject_keeps_its_slot_when_its_only_storyline_has_no_fact_to_show():
    """The week's one environment storyline (COP31) with no fact to show:
    leaving bare storylines out dropped environment from the revision; ranked
    after the others, it still takes environment's slot (review of the late fixes)."""
    entries, links = real_window("2026-11-28", "2026-12-03")
    entries = [(d, {**s, "f": ["এই অনুদান আগামী মাসে ছাড় হবে।"]} if s.get("subject") == ENV else s) for d, s in entries]
    top = top_entries(entries, 10, today=date(2026, 12, 4), links=links)
    (env,) = [s for _d, s in top if s["subject"] == ENV]
    assert env["f"] == [] and "কপ৩১" in env["h"] and sum(1 for _d, s in top if s["f"]) == 9


def test_bare_storylines_only_fill_the_slots_storylines_with_facts_leave():
    """Quotas left the storylines with facts two slots short, and every bare
    storyline competed again: three scoring 90 pushed out three with facts."""
    from app.revision import Thread, _pick_threads

    def thread(i, subject, score):
        return Thread(f"t{i}", [("2026-12-01", {"h": f"শিরোনাম {i}", "subject": subject, "score": score}, i)])

    rich = [thread(i, subject, 75 + i % 4) for i, subject in enumerate([EC] * 4 + [IA] * 4 + [CG] * 4 + [AW] * 4)]
    bare = [thread(100, EC, 90), thread(101, IA, 90), thread(102, FP, 90), thread(103, ENV, 75), thread(104, BD, 72)]
    picks = {t.id for t, _subject in _pick_threads(rich + bare, 10, {t.id for t in rich})}
    assert len(picks) == 10 and picks - {t.id for t in rich} == {"t103", "t104"}  # the reserved subjects' slots


def test_a_fact_restated_in_the_other_digit_grouping_is_shown_once():
    """A follow-up written after 12-04 groups '২,৩০,০০০' where its parent's
    stored fact says '২৩০,০০০': the repeat went unseen and pushed out a fact."""
    old = entry("2026-12-01", "বন্যায় উত্তরাঞ্চলের কৃষকের ব্যাপক ক্ষতি", "flood", ENV, 80.0,
                facts=["বন্যায় বাংলাদেশে প্রায় ২৩০,০০০ কৃষক পরিবার ক্ষতিগ্রস্ত হয়েছে।", "বন্যায় প্রায় ৮০ হাজার হেক্টর জমির ফসল নষ্ট হয়েছে।"],
                eid="ev_flood")
    new = entry("2026-12-03", "বন্যার্ত কৃষকদের জন্য সরকারের প্রণোদনা ঘোষণা", "flood", ENV, 78.0,
                facts=["বন্যায় বাংলাদেশে প্রায় ২,৩০,০০০ কৃষক পরিবার ক্ষতিগ্রস্ত হয়েছে।", "সরকার কৃষকদের জন্য ৫০০ কোটি টাকার প্রণোদনা ঘোষণা করেছে।"],
                eid="ev_aid", fu="ev_flood")
    ((_d, s),) = top_entries([old, new], 10, today=TODAY)
    assert sum("কৃষক পরিবার" in f for f in s["f"]) == 1 and any("হেক্টর" in f for f in s["f"])
    # Shown in one grouping, stored digests too.
    ((_d, _s, facts, _gk),) = weekly_items([old], TODAY)
    assert facts[0] == "বন্যায় বাংলাদেশে প্রায় ২,৩০,০০০ কৃষক পরিবার ক্ষতিগ্রস্ত হয়েছে।"


def test_next_week_is_relative_time_a_masterplan_is_not():
    dropped = ["আগামী সপ্তাহে চীনে অ্যাপেক সম্মেলনের ফাঁকে দুই নেতার বৈঠকের পরিকল্পনা রয়েছে।", "আগামী মাসে নতুন মুদ্রানীতি ঘোষণা করা হবে।",
               "দুই নেতা next week বৈঠকে বসবেন।", "রিজার্ভ last month কমেছে।",
               # This year and next <month> are wrong once the year or month turns (review of 12-03).
               "রপ্তানি আয় এই বছর ১০ শতাংশ বেড়েছে।", "সরকার আশা করছে আইএমএফের সঙ্গে আলোচনা আগামী জানুয়ারির মধ্যে শেষ হবে।",
               "নির্বাচন আগামী ফেব্রুয়ারিতে হবে।", "নির্বাচন পাঁচ ধাপে আগামী জানুয়ারি থেকে মে পর্যন্ত করার পরিকল্পনা আছে",
               "নির্বাচন আগামী জুলাইয়ে হবে।", "আলোচনা আগামী জুলাইয়ের মধ্যে শেষ হবে।",
               # Only a year right after the bare month keeps it (review of the 12-03 fixes).
               "আগামী মার্চে ১২০০ মেগাওয়াট বিদ্যুৎ জাতীয় গ্রিডে যুক্ত হবে।", "আগামী জানুয়ারিতে ২০২৭ সালের বাজেট ঘোষণা করা হবে।",
               "আগামী জুলাই ১২০০ মেগাওয়াট যুক্ত হবে।"]
    kept = ["ঢাকার জন্য এই মাস্টারপ্ল্যান ২০৩৫ সাল পর্যন্ত কার্যকর থাকবে।", "আগামী মেয়াদে নতুন সরকার দায়িত্ব নেবে।",
            "নতুন শুল্ক আগামী জানুয়ারি ২০২৭ থেকে কার্যকর হবে।", "নতুন শুল্ক আগামী জানুয়ারি, ২০২৭ থেকে কার্যকর হবে।"]  # a stated year keeps it true
    assert weekly_facts(dropped + kept) == kept


def test_english_names_and_titles_are_not_english_leftovers():
    """The Latin share counted names, quoted titles and bracketed glosses: the
    Booker winner's novel and the Bank Resolution Act were dropped from the
    weekly and the monthly (review of 12-03). English left in a fact still goes."""
    kept = ["জন হ্যারিসন ২০২৬ বুকার পুরস্কার জিতেছেন তাঁর উপন্যাস ‘The End of Everything’ এর জন্য।",
            "বাংলাদেশ ব্যাংক নীতিগতভাবে পদ্মা ব্যাংককে Bank Resolution Act, 2026-এর আওতায় আনার সিদ্ধান্ত নিয়েছে।",
            "থাইল্যান্ড বাংলাদেশের Regional Comprehensive Economic Partnership (RCEP)-এ যোগদানের আকাঙ্ক্ষাকে সমর্থন জানিয়েছে।",
            "খসড়া ‘Gram Sarkar Act 2026’ প্রস্তুত করেছে স্থানীয় সরকার বিভাগ।",
            "পদ্মা ব্যাংকের ঋণের ৮৯ শতাংশ অকার্যকর ঋণ [non-performing] হয়ে গেছে।"]
    dropped = ["The cabinet approved the draft law on Monday.",
               "স্টকব্রোকারদের নেগেটিভ ইক্যুইটি ও unrealised losses সমন্বয়ের সময়সীমা 2030 পর্যন্ত বাড়ানো হয়েছে।",
               "প্রতিবছর ন্যূনতম 25 percent provision রাখতে হবে।", "খেলাপি ঋণ Tk ৬ লাখ ২৭ হাজার ৪০৪ কোটি।"]
    assert weekly_facts(kept + dropped) == kept


def test_the_monthly_pdf_shows_facts_as_the_weekly_does():
    """The December monthly goes out on 1 January: an "এই মাসের মধ্যেই" fact
    the weekly drops was still printed there (review of 12-03)."""
    stale = "চূড়ান্ত অনুমোদনের পর এই মাসের মধ্যেই চুক্তি স্বাক্ষর হবে বলে বেবিচক জানিয়েছে।"
    good = "বাংলাদেশ বিমান ও বোয়িংয়ের মধ্যে ১০টি উড়োজাহাজ কেনার চুক্তি হয়েছে।"
    entries = [entry("2026-11-09", "বোয়িংয়ের সঙ্গে উড়োজাহাজ কেনার চুক্তি", "bd_trade_industry", EC, 80.0, facts=[stale, good])]
    html = render_monthly_pdf_html("2026-11", entries, "", today=date(2026, 12, 1))
    assert good in html and "এই মাসের মধ্যেই" not in html


def test_a_monthly_story_without_facts_or_a_headline():
    """No empty list under a story whose facts all went; a story with no
    headline (damaged) is left out and not counted; unknown subjects share one
    section (review of 12-03)."""
    entries = [entry("2026-11-26", "বিশ্বে ২০২৫ সালে ৪৭,০০০ নারী ও কন্যাশিশু হত্যা হয়েছে", "x", IA, 70.0, facts=["হামলায় ২৭ জন আহত হয়েছে।"]),
               ("2026-11-27", {"h": None, "subject": ["x"], "topic": 5, "f": ["বাংলাদেশ ব্যাংক দেশের কেন্দ্রীয় ব্যাংক।"]}),
               ("2026-11-27", {"h": "অচেনা বিষয় এক", "subject": "nope", "topic": 5, "src": 3, "u": 4, "f": "x"}),
               ("2026-11-28", {"h": "অচেনা বিষয় দুই", "subject": ["x"], "f": ["বাংলাদেশ ব্যাংক দেশের কেন্দ্রীয় ব্যাংক।"]})]
    html = render_monthly_pdf_html("2026-11", entries, "", today=date(2026, 12, 1))
    assert "<ul></ul>" not in html and "৪৭,০০০ নারী" in html
    assert "৩টি খবর" in html and html.count("অন্যান্য") == 1 and "অচেনা বিষয় দুই" in html


def test_a_damaged_digest_record_is_skipped_not_fatal():
    """Read before the guarded weekly code (GK memory, the monthly PDF): one bad
    record stopped every edition (review of 12-03)."""
    good = {"date": "2026-12-02", "stories": [entry("2026-12-02", "ভালো খবর", "bd_trade_industry", EC, 80.0)[1]]}
    state = {"digest": {"a": good, "b": "x", "c": {"date": "2026-12-01", "stories": None},
                        "d": {"date": "2026-12-01", "stories": ["x", None]}, "e": {"stories": []}}}
    assert [s["h"] for _d, s in entries_between(state, date(2026, 11, 1), date(2026, 12, 3))] == ["ভালো খবর"]
    assert entries_between({"digest": None}, date(2026, 11, 1), date(2026, 12, 3)) == []
    state["digest"]["f"] = {"date": "2026-11-2", "stories": []}  # not a date the monthly can print
    state["digest"]["g"] = {"date": "2026-13-45", "stories": []}
    assert len(entries_between(state, date(2026, 11, 1), date(2026, 12, 3))) == 1
    # Saving the next edition's digest prunes them instead of failing (the run used to be recorded failed).
    story = {"event_id": "e9", "primary_url": "https://example.com/9", "primary_source": "X",
             "analysis": {"headline_bn": "নতুন খবর", "categories": [EC], "score": 70, "key_facts": [], "static_gk": []}}
    record_digest(state, {"date": "2026-12-03", "edition_date": "2026-12-03"}, [story], 40)
    assert set(state["digest"]) == {"a", "c", "d", "2026-12-03"}
    broken = {"digest": ["x"]}
    record_digest(broken, {"date": "2026-12-03", "edition_date": "2026-12-03"}, [story], 40)
    assert list(broken["digest"]) == ["2026-12-03"]


def test_english_number_words_and_phrases_are_leftovers():
    dropped = [
        "বিশ্বে ৪১ million মানুষ এইচআইভি নিয়ে বেঁচে আছেন এবং ৪৪ million মানুষ এইডস-সম্পর্কিত অসুখে মারা গেছেন বলে উল্লেখ করা হয়েছে।",
        "২০২৫ সালে প্রায় ১.২ million মানুষ এইচআইভিতে আক্রান্ত হয়েছে এবং ৫৭০,০০০ মানুষ এইডস-সম্পর্কিত অসুখে মারা গেছে।",
        "জুন পর্যন্ত ব্যাংকিং খাতে মোট বকেয়া ঋণ ছিল Tk 18,505,95 কোটি এবং খেলাপি ঋণ ছিল 32.78 percent।",
        "সেপ্টেম্বর শেষে খেলাপি ঋণ বেড়ে Tk 6,27,400 crore হয়েছে।", "দেশের বৈদেশিক মুদ্রার রিজার্ভ ৩২ billion ডলারে দাঁড়িয়েছে।",
        "সেপ্টেম্বর শেষে খেলাপি ঋণের হার ৩৩.৮ per cent হয়েছে।", "একটি নতুন প্ল্যাটফর্ম শহরগুলোকে climate shocks থেকে সুরক্ষা দিতে চায়।",
    ]
    kept = ["পোশাকশ্রমিকদের ন্যূনতম মজুরি ১৭ হাজার টাকা (Tk 17,000) নির্ধারিত হয়েছে।", "আন্তর্জাতিক বিচার আদালত (ICJ) জাতিসংঘের প্রধান বিচারিক অঙ্গ।",
            "COP31 সম্মেলন তুরস্কের আন্তালিয়ায় অনুষ্ঠিত হয়।", "নতুন করদাতাদের রিটার্ন জমার deadline ৩০ জুন ২০২৬ পর্যন্ত বাড়ানো হয়েছে।",
            "সেপ্টেম্বর-ডিসেম্বর ২০২৬ লিন সিজনে বাংলাদেশে ১৮.১ মিলিয়ন মানুষ তীব্র খাদ্য অনিরাপত্তার মুখে পড়তে পারে।"]
    assert weekly_facts(dropped + kept) == kept


def test_a_fact_is_shown_once_in_the_whole_revision():
    # The 11-27 revision said the ICJ ruled genocide in two storylines' entries.
    comply = entry("2026-11-27", "মিয়ানমার আইসিজে-র গণহত্যা-সংক্রান্ত আদেশ মানবে না", "icj", IA, 85.5,
                   facts=["আন্তর্জাতিক বিচার আদালত (ICJ) রায় দিয়েছে যে ২০১৭ সালে মিয়ানমারের নিরাপত্তা বাহিনী রোহিঙ্গাদের বিরুদ্ধে গণহত্যা করেছে।"])
    visit = entry("2026-11-21", "শরণার্থীশিবিরে জাতিসংঘ সাধারণ পরিষদ সভাপতির সফর", "unga", FP, 83.5,
                  facts=["জাতিসংঘ সাধারণ পরিষদের সভাপতি কক্সবাজারের রোহিঙ্গা শরণার্থীশিবিরে গেছেন।", "ICJ মিয়ানমারের বিরুদ্ধে রোহিঙ্গাদের ওপর গণহত্যার রায় দিয়েছে।"])
    by_head = {s["h"]: s for _d, s in top_entries([visit, comply], 10, today=date(2026, 11, 27))}
    assert len(by_head) == 2 and by_head[comply[1]["h"]]["f"] == comply[1]["f"]
    assert by_head[visit[1]["h"]]["f"] == visit[1]["f"][:1]  # the better storyline already says it
    # One wording, other figures: both facts stay; the same figures reworded go.
    subsidy = entry("2026-12-01", "চলতি বছর জ্বালানি তেলে বিপিসির লোকসান ২৭ হাজার ৬৬৯ কোটি টাকা", "energy", EC, 80.0,
                    facts=["২০২৫-২৬ অর্থবছরে বিদ্যুৎ খাতে সরকার ৪৩ হাজার ১৯৬ কোটি টাকা ভর্তুকি দিয়েছে।",
                           "২০২৫-২৬ অর্থবছরে এলএনজি খাতে সরকার ১৪ হাজার ৬০০ কোটি টাকা ভর্তুকি দিয়েছে।",
                           "সরকার ২০২৫-২৬ অর্থবছরে বিদ্যুৎ খাতে ৪৩ হাজার ১৯৬ কোটি টাকা ভর্তুকি দেয়।"])
    ((_d, s),) = top_entries([subsidy], 10, today=TODAY)
    assert s["f"] == subsidy[1]["f"][:2]


def test_the_newest_story_with_a_fact_to_show_heads_the_entry():
    # The 11-27 revision's top storyline: the newest story's facts were all English leftovers.
    npl = entry("2026-11-24", "ব্যাংক খাতে খেলাপি ঋণ সোয়া ৬ লাখ কোটি টাকা ছাড়াল", "bank", EC, 88.0,
                facts=["গত সেপ্টেম্বর শেষে ব্যাংক খাতের বিতরণ করা মোট ঋণের পরিমাণ ছিল ১৮ লাখ ৫৬ হাজার ১৬৯ কোটি টাকা।"], eid="ev_npl")
    relief = entry("2026-11-25", "রিলিফ সত্ত্বেও খেলাপি ঋণ কমেনি; নতুন সীমা নির্ধারণের পরিকল্পনা", "bank", EC, 82.0,
                   facts=["সেপ্টেম্বর শেষে খেলাপি ঋণ বেড়ে Tk 6,27,400 crore হয়েছে।"], eid="ev_relief", fu="ev_npl")
    ((day, s),) = top_entries([npl, relief], 10, today=date(2026, 11, 27))
    assert (s["h"], s["u"], s["f"]) == (npl[1]["h"], npl[1]["u"], npl[1]["f"])
    assert (day, s["days"], s["since"], s["score"]) == ("2026-11-25", 2, "2026-11-24", 90.0)  # still the newest day
    # With nothing to show, the newest story heads it.
    ((day, s),) = top_entries([(d, {**x, "f": []}) for d, x in (npl, relief)], 10, today=date(2026, 11, 27))
    assert (s["h"], s["f"]) == (relief[1]["h"], [])


# ------------------------------------------------------------------ the real weeklies of 11-27 and 12-04


def assert_sound(top):
    """What every real weekly must be: 10 entries in date order, at most
    PER_SUBJECT per subject, science, environment and Bangladesh affairs
    present, no GK line or fact twice, no English number or currency word."""
    subjects = Counter(s["subject"] for _d, s in top)
    assert len(top) == 10 and max(subjects.values()) <= PER_SUBJECT and {SCI, ENV, BD} <= subjects.keys()
    assert [d for d, _s in top] == sorted(d for d, _s in top)
    gk = [_line_key(g) for _d, s in top for g in s["g"]]
    facts = [_nfc(f) for _d, s in top for f in s["f"]]
    assert len(gk) == len(set(gk)) and len(facts) == len(set(facts))
    assert not [f for f in facts if re.search(r"(?<![A-Za-z])(?:Tk|crore|lakh|million|billion|percent)(?![A-Za-z])", f, re.I)]
    return facts


def test_the_real_weekly_of_2026_11_27():
    entries, links = real_window("2026-11-21", "2026-11-27")
    top = top_entries(entries, 10, today=date(2026, 11, 27), links=links)
    facts = assert_sound(top)
    assert sum(_nfc("রায় দিয়েছে") in f for f in facts) == 1  # the ICJ ruling, once
    ((day, npl),) = [(d, s) for d, s in top if s["thread"] == "ev_b7fba6f688df"]
    assert _nfc(npl["h"]) == _nfc("ব্যাংক খাতে খেলাপি ঋণ সোয়া ৬ লাখ কোটি টাকা ছাড়াল") and npl["f"]
    assert (day, npl["days"], npl["score"]) == ("2026-11-25", 3, 92.0)


def test_the_real_weekly_of_2026_12_04():
    entries, links = real_window("2026-11-28", "2026-12-03")
    top = top_entries(entries, 10, today=TODAY, links=links)
    assert_sound(top)
    by_thread = {s["thread"]: (d, s) for d, s in top}
    _day, aids = by_thread["ev_c7ccbf03394c"]
    assert _nfc(aids["h"]).startswith(_nfc("এইডস নির্মূলে")) and len(aids["f"]) == 1 and aids["g"]
    day, mag = by_thread["ev_cb0894f78ead"]
    assert (day, mag["days"], mag["since"], mag["score"]) == ("2026-12-03", 3, "2026-12-01", 89.5)
    assert _nfc(mag["h"]).startswith(_nfc("এক বছর নির্বাহী")) and len(mag["f"]) == 3
