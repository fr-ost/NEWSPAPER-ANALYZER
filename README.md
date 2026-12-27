<p align="center">
  <img width="100%" alt="Masthead of the BCS Newspaper Engine. A black and sepia rectangle. Daily grounded BCS briefing, 08:00 Asia/Dhaka." src="https://capsule-render.vercel.app/api?type=rect&color=0:1C1917,55:3E2723,100:6B4F3A&height=200&section=header&text=BCS%20Newspaper%20Engine&fontSize=42&fontColor=F4EFE6&fontFamily=Georgia&fontAlignY=36&desc=Daily%20grounded%20BCS%20briefing%20%C2%B7%2008%3A00%20Asia%2FDhaka&descAlignY=63&descSize=16&animation=fadeIn"/>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://readme-typing-svg.demolab.com?font=Georgia&weight=400&size=21&duration=3600&pause=700&color=F4EFE6&center=true&vCenter=true&width=820&height=46&lines=Daily+BCS+current-affairs+briefing;Bengali+notes+grounded+in+the+article;Telegram+quizzes%2C+polls%2C+and+a+PDF;OpenAI%2C+with+free+Gemini+fallback;08%3A00+Asia%2FDhaka+%C2%B7+Friday+revision" />
    <source media="(prefers-color-scheme: light)" srcset="https://readme-typing-svg.demolab.com?font=Georgia&weight=400&size=21&duration=3600&pause=700&color=3E2723&center=true&vCenter=true&width=820&height=46&lines=Daily+BCS+current-affairs+briefing;Bengali+notes+grounded+in+the+article;Telegram+quizzes%2C+polls%2C+and+a+PDF;OpenAI%2C+with+free+Gemini+fallback;08%3A00+Asia%2FDhaka+%C2%B7+Friday+revision" />
    <img width="820" alt="Daily BCS current-affairs briefing. Bengali notes grounded in the article. Telegram quizzes, polls, and a PDF. OpenAI, with free Gemini fallback. 08:00 Asia/Dhaka, with a Friday revision." src="https://readme-typing-svg.demolab.com?font=Georgia&weight=400&size=21&duration=3600&pause=700&color=3E2723&center=true&vCenter=true&width=820&height=46&lines=Daily+BCS+current-affairs+briefing;Bengali+notes+grounded+in+the+article;Telegram+quizzes%2C+polls%2C+and+a+PDF;OpenAI%2C+with+free+Gemini+fallback;08%3A00+Asia%2FDhaka+%C2%B7+Friday+revision" />
  </picture>
</p>

# BCS Newspaper Engine

**A personal, cloud-run current-affairs briefing for Bangladesh Civil Service (BCS) preparation.**

<p align="center">
  <a href="https://www.python.org/"><img alt="Python 3.11 or newer" src="https://img.shields.io/badge/Python-3.11%2B-6B4F3A?style=flat&labelColor=1C1917"/></a>
  <a href="https://core.telegram.org/bots/api"><img alt="Telegram bot" src="https://img.shields.io/badge/Telegram-bot-1C1917?style=flat&labelColor=6B4F3A"/></a>
  <a href="https://github.com/fr-ost/NEWSPAPER-ANALYZER/actions/workflows/daily-briefing.yml"><img alt="Runs on GitHub Actions" src="https://img.shields.io/badge/GitHub_Actions-scheduled-6B4F3A?style=flat&labelColor=1C1917"/></a>
  <a href="https://platform.openai.com/"><img alt="OpenAI is the primary model" src="https://img.shields.io/badge/OpenAI-primary-1C1917?style=flat&labelColor=3E2723"/></a>
  <a href="https://ai.google.dev/gemini-api/docs"><img alt="Gemini is the free fallback" src="https://img.shields.io/badge/Gemini-fallback-6B4F3A?style=flat&labelColor=1C1917"/></a>
  <a href="#sources"><img alt="Reads RSS and Atom feeds" src="https://img.shields.io/badge/RSS%2FAtom-feeds-1C1917?style=flat&labelColor=6B4F3A"/></a>
  <a href="https://docs.pytest.org/"><img alt="Tested with pytest" src="https://img.shields.io/badge/pytest-tested-6B4F3A?style=flat&labelColor=3E2723"/></a>
</p>

<p align="center">
  <img alt="Target delivery time 08:00 Asia/Dhaka" src="https://img.shields.io/badge/08%3A00-Asia%2FDhaka-F4EFE6?style=flat&labelColor=1C1917"/>
  <img alt="Study notes are written in Bengali" src="https://img.shields.io/badge/Notes-Bengali-F4EFE6?style=flat&labelColor=6B4F3A"/>
  <img alt="Telegram quiz polls and a PDF edition" src="https://img.shields.io/badge/Quizzes_%2B_PDF-edition-1C1917?style=flat&labelColor=6B4F3A"/>
</p>

| Vol. 1.0 | Dhaka | 08:00 Asia/Dhaka |
|---|---|---|
| One organised edition | Bengali notes, three quizzes, a PDF | Friday revision, and a monthly PDF on the 1st |

> **Public or private, subscribers stay private.** The workflow commits `state/state.json` (what was read each day) and keeps subscribers' Telegram chat ids and first names **encrypted** in `state/state.private.enc`. No subscriber's chat id or name is committed in plain text (apart from history from before the encryption was switched on, in December 2026, and the owner's own chat id while it sits in `config/settings.toml`: the `TELE_OWNER_CHAT_ID` secret avoids that), and no credentials are ever committed. A **public** repository gets free Actions minutes, which the overnight wait behind reliable 08:00 delivery needs. See [Step 0](#step-0--public-or-private) and [Cost](#cost).

**In this number**

| No. | In this number | No. | In this number |
|---|---|---|---|
| 01 | [Overview](#overview) | 14 | [AI providers](#providers) |
| 02 | [A briefing](#briefing) | 15 | [Getting started](#setup) |
| 03 | [Key features](#features) | 16 | [Configuration](#configuration) |
| 04 | [How stories are selected](#selection) | 17 | [Usage](#usage) |
| 05 | [Factual grounding](#grounding) | 18 | [State and recovery](#state) |
| 06 | [News sources](#sources) | 19 | [Logs and troubleshooting](#logs) |
| 07 | [Partial editions](#partial) | 20 | [Disabling the schedule](#schedule-off) |
| 08 | [Architecture](#architecture) | 21 | [A local model](#local-model) |
| 09 | [Project structure](#structure) | 22 | [Testing](#testing) |
| 10 | [Tech stack](#stack) | 23 | [Security and privacy](#security) |
| 11 | [Scheduled runs and the PDF](#pdf) | 24 | [Configuration reference](#config-reference) |
| 12 | [Subscribers](#subscribers) | 25 | [Credits](#credits) |
| 13 | [Cost and free-tier limits](#cost) | 26 | [The app feed](#app) and the [Android app](#android) |

---

**I · Front page**

<a id="overview"></a>

## The lead · Overview

Every morning (target **08:00 Asia/Dhaka**) a GitHub Actions job builds one edition and sends it on Telegram.

1. **Collect** recent news from verified RSS/Atom feeds. The same feeds are read several times during the day, with no AI calls, because a feed only shows its newest items.
2. **Merge** duplicate reports of the same event.
3. **Screen** stories for BCS relevance. OpenAI is the default. Gemini's free tier is the automatic fallback. Screening is one lightweight call per batch.
4. **Read** the accessible article text and write **grounded Bengali study notes**.
5. **Rank** with a configurable rubric: **5–8** stories on a normal day, fewer on a thin day, never padded.
6. **Write three validated MCQs** from verified facts, sent as **Telegram quiz polls** (tap an answer, see right/wrong and the explanation at once).
7. **Send one organised edition** to everyone who subscribed (and, optionally, a public channel), then a short "which stories were useful?" poll and a **PDF copy**.

Every **Friday** the edition adds a **weekly revision**: the week's 10 most important storylines (a story followed over several days appears once) with their must-remember facts, and **10 extra MCQs**. On the **1st of each month** it also sends a **monthly current-affairs PDF** of the previous month. The owner gets a private weekly health report.

Expected model cost: roughly **US$2–8 per month (≈ ৳250–1,000)** of prepaid OpenAI credit, depending on the model. If the credit runs out, the free Gemini fallback takes over, so the briefing keeps coming. GitHub Actions and Telegram are free. Details in [Cost](#cost).

> **Off the wire.** No keys yet? `python -m app run --offline` renders a full sample edition (text and, if Chrome or Chromium is installed, the PDF) from bundled fictional data.

<a id="briefing"></a>

## The front page · What a briefing looks like

```
📰 প্রাত্যহিক — ২৩ অক্টোবর ২০২৬
বিসিএস দৈনিক ব্রিফিং
📚 ৬টি খবর · ⏱ পড়তে প্রায় ১০ মিনিট
আজকের শিরোনাম                     ← index of the day's headlines
১. … ২. … ৩. …

১. <headline stating the core fact, in Bengali>
🏷 অর্থনীতি | প্রিলি + লিখিত | স্কোর ৭৪/১০০
📰 The Daily Star, প্রথম আলো · ২২ অক্টোবর ২০২৬
🎯 সিলেবাস: বাজেট, রাজস্ব, এডিপি ও সরকারি ঋণ
কী ঘটেছে: …                       ← summary grounded in the article
🆕 নতুন কী: … (আগের খবর: …)          ← only for a follow-up of an earlier story
📌 প্রিলির জন্য মনে রাখুন (প্রতিবেদন থেকে): • … (at most 3)  ← each fact matched to a quote in the article
আরও তথ্য (প্রতিবেদন থেকে): • …
বক্তাদের দাবি (কথার সারমর্ম, হুবহু উদ্ধৃতি বা যাচাই করা তথ্য নয়): • X: …
বিসিএস-এ কেন গুরুত্বপূর্ণ: …
✍️ লিখিত উত্তরের পয়েন্ট (AI বিশ্লেষণ): • … • …   ← clearly labelled analysis
📚 প্রাসঙ্গিক সাধারণ জ্ঞান (প্রতিবেদনের বাইরের তথ্য; AI দুইবার আলাদাভাবে মিলিয়ে দেখেছে …): • …
📝 সম্ভাব্য লিখিত প্রশ্ন: …
🔗 The Daily Star | প্রথম আলো
🏛 সংশ্লিষ্ট দপ্তরের ওয়েবসাইট: Bangladesh Bank

… more stories …

📅 সাপ্তাহিক রিভিশন (Fridays)      ← the week's top stories: 📌 facts and 📚 GK, then 10 MCQs (answers in spoilers)

🧠 আজকের অনুশীলনী: নিচে ৩টি কুইজ
[quiz poll] প্রশ্ন ১. …           ← tap an answer: Telegram shows right/wrong and the 💡 explanation
[quiz poll] প্রশ্ন ২. …
[quiz poll] প্রশ্ন ৩. …
[poll] 📊 আজকের কোন খবরগুলো আপনার প্রস্তুতিতে কাজে লাগবে?   ← anonymous; results go into the owner's report
```

A question too long for Telegram's quiz limits (300 characters, options 100) is sent as text with the answer in a spoiler instead. Turn quizzes or the feedback poll off with `telegram.mcq_as_quiz` / `telegram.feedback_poll`.

After the messages and polls, each subscriber also receives `Prattohik-<date>.pdf`. On Fridays that PDF includes the weekly revision pages. On the 1st it is joined by `Prattohik-Monthly-<YYYY-MM>.pdf`, the previous month's facts and GK grouped by subject. The edition is laid out for A4 (good for printing or saving), with the must-remember facts and related GK highlighted, the MCQ answers on a separate page, and a one-page **revision sheet** (every 📌 fact and 📚 GK item of the day) at the end.

<a id="features"></a>

## The slate · Key features

| Desk | What it does |
|---|---|
| Verified feeds | RSS/Atom only, with `robots.txt`, timeouts, and size caps. Daytime collection uses no model calls. |
| One event, one note | Same URL, title, or excerpt collapses into a single story. A story is never sent twice. |
| Five syllabus gates | Section filters, a syllabus topic, story-type bans, a score floor, and diversity caps. Code enforces every gate. |
| Grounded Bengali notes | Every key fact needs a verbatim quote. Sentences with numbers that are not in the article are removed. |
| Three quiz polls | MCQs must cite a verified fact and, when the check can run, pass a blind answer-key check. Telegram shows right/wrong and the explanation. Fewer than three valid questions means fewer are sent. |
| Feedback poll | Anonymous "which stories helped?" poll. Results land in the owner's Friday report. |
| PDF edition | Headless Chrome, Noto fonts for Bengali, sent after the text. Best effort: if it fails, the text edition still goes out. |
| Friday and the 1st | Weekly revision (10 storylines, 10 MCQs) and a monthly PDF of the previous month. |
| Sent at 08:00 | An overnight wait on GitHub's runner builds the edition at 07:15 with the morning's news and sends it at 08:00 Asia/Dhaka, at most once a day, however late GitHub starts its timers. |
| OpenAI, then Gemini | Prepaid OpenAI by default. Free-tier Gemini takes over when credit, the key, or the model fails. |
| Public bot, optional channel | `/start` subscribes. An invite code can close it. A channel post reaches any number of readers at once. |

---

**II · Editorial**

<a id="selection"></a>

## The assignment desk · How stories are selected

Selection was recalibrated after real editions included opinion columns, local notices, party politics, crime, a single company's offers, and foreign domestic trivia. It was tightened again in December 2026, after an audit of 12 editions found weak, repeated, and duplicate stories. A story has to pass five gates. Every gate is enforced by code, not only by asking the model.

1. **Section and title pre-filter, before any AI call** (`[filters]` in `config/settings.toml`). It drops URL sections such as `/sports/`, `/entertainment/`, `/lifestyle/`, `/opinion/`, `/religion/`, `/bangladesh/district/`, `/bangladesh/crime/`, and `/video/`, plus junk titles ("আজ টিভিতে", horoscopes). This removes about 30–40% of items at no cost.
2. **Screening against the syllabus profile** (`config/syllabus.toml`). The model must give a **story type** and one of **42 syllabus topics**, built from the BPSC preliminary syllabus and written papers 005, 007, and 010 (constitution, budget, monetary policy, bilateral relations, Rohingya, climate diplomacy, UN system, conflicts, awards, indices, and the rest of that profile).
   - Code rejects opinion, feature, crime/accident, local admin, party politics, individual court cases, corporate/commercial news, **daily market prices and rates**, **speculation** ("may rise", undecided demands), foreign domestic trivia, sports, entertainment, and lifestyle, whatever the model decided.
   - An item with no valid syllabus topic is rejected.
   - "Maybe" items are dropped unless their priority is at least 7 (6 on science and environment topics).
   - The prompt spells out what deserves priority 9–10 / 7–8 / 5–6 (a new head of government in a major country, or a UN decision about Bangladesh, is 9–10; official national statistics or a flagship UN report is 7–8). Analysis capacity (18 a run) goes to the highest priority first, with one call each kept for the best science and the best environment item. A story below priority 7 is analysed only if its topic could fill a reserved slot (step 4).
   - **No repeats.** Screening sees the headlines sent in the last 7 days. A candidate about the same event, report, or data release is rejected unless it carries a genuine new development: only a decision, law, agreement, ruling, official data, outcome, appointment, or milestone counts. A follow-up gets a **🆕 নতুন কী** line and must add at least two facts not sent before. Deterministic checks catch what the model misses: the same syllabus topic and distinctive figures as a story already sent, a headline that nearly repeats one from the last week, or three shared rare words (one event, so the edition takes one report).
3. **Full analysis with calibrated scoring.** The prompt defines what each score level means (most news is 3–6; 9–10 only for must-know items). A story needs **syllabus relevance ≥ 7** and a valid syllabus topic.
4. **Ranking.** Total score **≥ 70** and screening priority **≥ 7** for a normal slot, at most **one story per syllabus topic** (two shipbreaking stories cannot both get in), at most **4 per topic over 7 days** (priority 9–10 exempt), at most **3 per subject**, and 8 at most. **Balance:** science & technology, Bangladesh affairs, and environment each keep a slot when a story of theirs scores ≥ 70, even at priority 5–6 (they were under-represented). Only science topics fill the science slot. The lowest-scoring story of an over-represented subject makes way. A story that lost in the last edition loses 6 points, so it does not simply come back a day late; one about the same event as a story sent there is dropped.
   - **Thin days.** When fewer than 5 stories pass (`edition.min_target_stories`), the run analyses up to 10 more screened stories of priority 6 (`selection.topup_min_priority`, 3 calls per missing story, within the run's 18), and the top-up may take one more story per topic and two more per topic over 7 days. Every other gate still holds: score ≥ 70, syllabus relevance ≥ 7, no repeats. A second story on a topic must be another event: its Bengali note is compared with the first one's too, which catches an English and a Bengali report of one event whose titles share no word (the first preview took both Prothom Alo's and the Daily Star's report of one Bangladesh Bank order). This came after December 5–21, 2026 averaged 4.6 stories (one on two days) against 7.8 before. The run log marks these picks "(thin-day top-up)". The daily edition only: a `live` run's extra edition carries only what is new and passes the usual bar.
5. **No padding.** If only 2 stories pass even then, the edition has 2.

Each story shows its **🎯 syllabus topic**, at most three **📌 must-remember facts** for prelims (chosen for durable exam value, not every number), **✍️ written-answer points**, and a BPSC-style **📝 written question**. The exam-focus label (প্রিলি / লিখিত / প্রিলি + লিখিত) is derived in code from those, not guessed. Every run logs a *selection report* (pre-filtered count, screening outcomes by reason, analysis rejections, selected stories with topic and score). See it under the run's "Run (…)" step in the Actions tab.

**Tuning**

- Too strict or too loose? Adjust `selection.min_syllabus_relevance`, `edition.min_story_score`, `selection.min_priority_normal`, `selection.maybe_min_priority`, `selection.max_stories_per_topic_week`, and the thin-day top-up (`edition.min_target_stories`, `selection.topup_min_priority`, `analysis.topup_max_analyses`) in `config/settings.toml`.
- Add or rename topics, or add good and bad examples, in `config/syllabus.toml`.
- Drop a whole section with `filters.exclude_url_paths`.

Subject mapping follows the BPSC BCS syllabus: preliminary subjects are Bangladesh affairs, international affairs, geography/environment/disaster management, general science, computer & ICT, and ethics/values/good governance. Written papers: 005 Bangladesh Affairs, 007 International Affairs, 010 General Science & Technology. Confirm the latest syllabus at <https://bpsc.gov.bd>.

<a id="grounding"></a>

## Corrections · Factual grounding

> The model writes the notes. Deterministic code decides what you see.

- **Every key fact needs a verbatim quote** from the retrieved text. Facts whose quote is not in the article are dropped.
- **Only the quote is in the paper's words.** For a Bengali source the prompt asks for another sentence than the paper's, with the same names, figures and meaning. A fact that still has eight or more words in a row from its quote (names and figures apart) is counted, never dropped: the log of each edition says how many, and `state/state.json` keeps the count under `runs` (`close_facts` of `bengali_facts`).
- **Numbers are checked.** Every number in a fact must appear in its quote. Any sentence in the summary, analysis, or background that contains a number not present in the article is removed. Bengali and English digits are normalised before comparison, and so are লাখ/হাজার and lakh/thousand (৮ লাখ = 8 lakh) and halves (সাড়ে ৭ হাজার = 7,500). A month a fact names must be in the quote, except the publication month and the month before (the source may say "this month" or "last month"); names such as জুলাই সনদ or লং মার্চ are not months. A fact may add a year the source leaves out only where it is certain: the publication year for a fact without a month, and for a month only the publication month and the month before (December is last year's in a January story), or a year the quote gives in words ("this year", "next year"). "From January" in a December story may be next year, so any other month keeps the year from the source or none. Last of all the engine itself puts the year or month in place of words such as "this fiscal year", "last year" or "last September", counted from the publication date, so that a note can be learnt months later and asked in a quiz; where the words could mean something else (another country's fiscal year, "last year" in a sentence about the budget) they stay. Money, units, and fiscal years are written in Bengali (২২,২১৩ কোটি টাকা, ২০২৪-২৫ অর্থবছর); an amount whose form is unclear ("Tk 500 ও 600 কোটি") is left as written, so the figure never changes.
- **📌 Prelims facts must stand alone.** Code removes the prelims mark from facts with relative dates (আজ, গতকাল), weekdays, what someone said, casualty counts, forecasts, or dates without a year. The quiz and the weekly revision skip facts with relative dates (also আগামী সপ্তাহে, আগের বছরে) or that lean on another sentence (a pronoun, or "প্রতিবেদনটি", "আদেশটি" at the start), in the Telegram text and the PDF alike.
- **Claims are separated from facts.** "X said …" goes under *বক্তাদের দাবি (কথার সারমর্ম, হুবহু উদ্ধৃতি বা যাচাই করা তথ্য নয়)*: the model's summary of what was said, not a quotation.
- **Analysis is labelled** *(AI বিশ্লেষণ)*. Background is labelled *(প্রতিবেদনের বাইরের সাধারণ প্রেক্ষাপট)* and may not contain figures.
- **Related static GK (📚 প্রাসঙ্গিক সাধারণ জ্ঞান) is checked by separate calls.** These are textbook facts that are *not* in the article: which amendment introduced a system, when an organisation was founded, where it is headquartered. The model proposes at most three per story, each with a question and a short answer. A **second, blind call** answers the questions without seeing those answers, and a **third call audits** each surviving sentence word by word. With a Gemini key these check calls go to Gemini, so a second model reviews the first (`llm.check_provider`). Code keeps an item only if the answers agree (numbers exactly, and with them any month or name, so "5 July" is not "5 June"; names by their words) and the checker is sure. Hedged statements, recent years, plans, current office-holders, rankings, changing statistics, trivia, anything restating the article's own figures, and repeats of items sent in the last 30 days are dropped. **Stored GK is checked again** by the current rules whenever it is reused (weekly revision, PDFs), so an item later found wrong is not repeated. The section is labelled as outside the article. An empty section is preferred to a wrong fact.
- **Excerpt-only stories are marked** ⚠️ and analysed only from the excerpt.
- A story with **no verifiable fact is excluded**, not padded.
- **MCQs** must cite a verified fact (an article fact, or a verified GK item for at most two of the three). The correct option's numbers must appear in that fact. The model writes up to nine candidates; the best six (at most two per story) get the answer-key check, and code keeps three. Each needs exactly 4 distinct options **of the same kind and unit** (no "crore" option in a percentage question, no bare number among names, no "all of the above"), must stand alone (no "প্রতিবেদন অনুযায়ী"), must not give the answer away, and at most one question per story. Numbers in the question must come from the fact, a wrong year may not lie within two years of a GK answer, and a GK question reuses the verified question and answer. A month the question names needs its year, so a news fact naming a month of unknown year is not quizzed. A **blind answer-key check** (Gemini when its key is set) answers the best candidates again, naming each answer by its option's text as well as its number (so a reply that counts options from 1 is still read right); if its reply is unusable, the rule-checked questions go out, and if it rejects every candidate the run log says so. A question asked in the last 30 days is not asked again. Fewer than 3 valid MCQs means fewer are sent, with a note.
- **Screening ids are validated.** The model can only reference candidate ids we supplied. Unknown ids are ignored.
- **Neutrality.** Prompts require political neutrality and forbid inferring motives.

The scoring weights (syllabus 30%, significance 25%, facts 20%, written potential 15%, novelty 10%) are **starting heuristics, not validated predictions of exam questions**. Change them in `config/settings.toml`. They must sum to 1.0.

<a id="sources"></a>

## The wire · News sources

Sources live in `config/sources.toml`. Each entry has a name, homepage, `feed_url` (only if verified), type, subject relevance, `enabled`, `fetch_articles`, timeout, retry limit, and a `verification` note.

**Feed status** (verified live from GitHub Actions with `verify-sources`, last on **2026-11-21**):

| Source | Feed | Status |
|---|---|---|
| Prothom Alo | `https://www.prothomalo.com/feed` | enabled: fresh; noisy sections are pre-filtered |
| BBC News বাংলা | `https://feeds.bbci.co.uk/bengali/rss.xml` | enabled: fresh; strong on international affairs |
| The Daily Star: Bangladesh / Business / Environment / World | `https://www.thedailystar.net/{news/bangladesh,business,environment,news/world}/rss.xml` | enabled: fresh |
| UN News (all) | `https://news.un.org/feed/subscribe/en/news/all/rss.xml` | enabled: fresh |
| BBC Science & Environment, BBC Technology | `https://feeds.bbci.co.uk/news/{science_and_environment,technology}/rss.xml` | enabled (2026-11-21): fresh; added because science was 4 of 103 stories |
| NASA news releases | `https://www.nasa.gov/news-release/feed/` | enabled (2026-11-21): fresh (rate-limited once, retried) |
| ScienceDaily (top science) | `https://www.sciencedaily.com/rss/top/science.xml` | enabled (2026-11-21): fresh; many pop-science items, screening rejects most |
| WHO news | `https://www.who.int/rss-feeds/news-english.xml` | **disabled**: stale (newest item 2026-10-10) |
| The Daily Star front page | `https://www.thedailystar.net/frontpage/rss.xml` | **disabled**: stale (newest item 2022) |
| Dhaka Tribune (main, business) | `https://www.dhakatribune.com/feed/…` | **disabled**: `robots.txt` disallows bots |
| UN News Asia-Pacific | regional feed | off (covered by UN News all) |
| BSS, Bangladesh Bank, BBS, MoFA | — | reference links only |

Tested and not added: Daily Star `/rss.xml` and TBS (stale); BSS, Kaler Kantho, and Samakal (`robots.txt` blocks bots); Financial Express and Jugantor (broken feeds).

**Run `verify-sources` (Step 6) and disable anything that fails.** A failing source never stops the others. Health is tracked in state. After 3 failed reads in a row that span about a day, the edition footer tells readers that the source has been unreachable for more than a day; the owner's weekly report lists failing sources sooner.

**Official sources.** Government sites without feeds are reference entries with `aliases`. When an article names an institution (for example "Bangladesh Bank" / "বাংলাদেশ ব্যাংক"), the story links that institution's homepage under "সংশ্লিষ্ট দপ্তরের ওয়েবসাইট" (the office's website, for the reader to check: nothing has been checked there). The app does not scrape government sites.

**Adding a source.** Find the feed link on the publisher's site (often in the page footer, or an HTML `link` tag with `rel="alternate"` and `type="application/rss+xml"`). Add a `[[source]]` block with `enabled = false`, run `verify-sources`, then enable it if it reports `OK`. Never guess feed URLs.

**Access rules.** The fetcher uses an honest user agent (`BCSNewspaperBot/1.0`), obeys `robots.txt`, never retries 401/403/451, and never bypasses paywalls or anti-bot protection. If a page is blocked, the story uses a clearly labelled **excerpt-only** analysis (when the feed excerpt is substantial) or is skipped.

<a id="partial"></a>

## Stop-press · Partial editions and quota exhaustion

The model can become unavailable mid-run (daily quota used up, per-minute limit, outage, retired model). Each error is handled differently:

| Situation | Behaviour |
|---|---|
| HTTP 429, per-minute limit | Wait the server's suggested delay (max 90 s), retry up to 3 times |
| HTTP 429, daily quota or `limit: 0` | Stop calling that model for this run, immediately |
| 5xx / network error | Exponential backoff with jitter, max 3 retries |
| Malformed JSON / blocked / truncated output | Retry once, then count a failed attempt for that story |
| 401/403/invalid key, 404 unknown model | Permanent: no retries, the run stops using that model |
| Own budget `max_calls_per_run` reached | Treated like quota exhaustion |

When this happens mid-run:

1. Every completed analysis is **already saved** (state is checkpointed after each story).
2. Completed, useful stories are sent as an edition labelled **⚠️ আংশিক সংস্করণ**, with the reason and the number of candidate stories still waiting.
3. Missing stories are never invented.
4. If nothing usable was produced, every subscriber gets one short **failure notice** instead (only once per day).
5. Unfinished stories stay queued. The next run (scheduled tomorrow, or a manual `live` run after a failure) continues where it stopped: no re-screening, no re-analysis of finished work. Quota failures do not count against a story. Other failures are retried at most `max_attempts_per_story` (3) times.
6. Stories older than `freshness_hours` (36 h) expire rather than pile up.

---

**III · The plant**

<a id="architecture"></a>

## The newsroom · Architecture

```
        ┌──── GitHub Actions: ticks → gate → overnight wait → build 07:15, 08:00 ┐
        │                                                                       │
 RSS ──▶│ A. collector.py   fetch feeds (robots.txt, timeouts, size caps)       │
 feeds  │        │          normalise URLs, parse dates safely                  │
        │ B. deduplicator.py  same URL / title / excerpt → one "event"          │
        │        │                                                              │
        │ C. screening.py   batched AI calls: relevance, categories, grouping   │──▶ OpenAI API
        │        │          (the model may only reference ids we gave it)       │    (prepaid)
        │ D. extractor.py   fetch article page, strip nav/ads/related blocks    │
        │        │          → full text, or labelled excerpt-only, or skip      │
        │ F. analysis.py    1 AI call per story → JSON note                     │──▶  (Gemini API if
        │      grounding.py drop facts whose quote isn't in the article and     │
        │        │          sentences with numbers not in the article           │
        │ E. scoring.py     weighted rubric → top 5–8 above threshold           │
        │ G. questions.py   MCQs → validated, answer key checked                │──▶  OpenAI fails)
        │        │                                                              │
        │    render.py      Bengali, HTML-escaped, phone-friendly sections      │
        │    subscribers.py read /start & /stop (getUpdates), update the list   │◀─▶ Telegram
        │    telegram_delivery.py  chunk ≤3800 chars, send to every subscriber, │──▶ Telegram
        │                   record message ids per subscriber                   │
        │        │                                                              │
        │    state.py       state/state.json (atomic, versioned), checkpointed  │
        │                   after every stage and every story                   │
        └────────┬──────────────────────────────────────────────────────────────┘
                 ▼
        git commit state/state.json → your repository (memory between runs)
```

A normal day is about **20–30 model requests**: up to **4** screening calls (160 candidates, batches of 40), up to **18** analyses, static-GK proposal, blind check, and audit (a second round is possible), and an MCQ call with its answer-key check. Fridays add the weekly MCQs and their check; on Fridays the optional GK and the daily check leave room for them. With a Gemini key the check calls go to Gemini. Each provider is hard-capped at **`llm.max_calls_per_run` (36)** per run, retries included.

<a id="structure"></a>

### The directory · Project structure

| Path | Purpose |
|---|---|
| `app/__main__.py` | CLI. Run `python -m app` plus a command. |
| `app/config.py` | Loads `config/settings.toml` and environment secrets |
| `app/sources.py` | Source registry (`config/sources.toml`) |
| `app/syllabus.py` | BCS syllabus profile (`config/syllabus.toml`) |
| `app/http.py` | Polite fetcher: `robots.txt`, timeouts, size caps, bounded retries |
| `app/collector.py` | Stage A — feeds → items |
| `app/deduplicator.py` | Stage B — duplicate detection, event grouping |
| `app/screening.py` | Stage C — relevance screening. Unknown model ids are ignored. |
| `app/extractor.py` | Stage D — article text, excerpt-only decision |
| `app/scoring.py` | Stage E — rubric scoring and ranking |
| `app/analysis.py`, `app/grounding.py` | Stage F — study notes and evidence checks |
| `app/named_time.py` | "This fiscal year" and "last month" in a note, named by year and month |
| `app/enrichment.py` | Related static GK: proposed, checked blind, audited, and checked again when reused |
| `app/questions.py` | Stage G — MCQ generation and validation |
| `app/render.py` | Telegram HTML (Bengali). Model text is escaped. |
| `app/pdf.py` | Edition PDF via headless Chrome |
| `app/revision.py` | Weekly revision and the monthly PDF, from stored digests |
| `app/telegram_delivery.py` | Chunking, sending, retries |
| `app/feed.py` | The public app feed: each edition sent as JSON, the archive index |
| `app/push.py` | App push notifications (Firebase Cloud Messaging HTTP v1) |
| `app/subscribers.py` | `/start`, `/stop`, optional invite code, subscriber list |
| `app/schedule_gate.py` | What a tick should do, and the overnight wait (sleep, wake, hand over). Standard library only. |
| `app/pipeline.py` | Orchestration, checkpoints, idempotency |
| `app/state.py` | Versioned JSON state store |
| `app/privacy.py` | Encrypted subscriber file (Fernet, key rotation), masked names for logs |
| `app/prompts.py` | Prompts with untrusted-content guards |
| `app/llm/` | `openai.py`, `gemini.py`, `ollama.py` (local), `mock.py` (offline and tests), shared client in `base.py` |
| `app/util.py` | Time, hashing, URL and text helpers |
| `requirements.txt`, `requirements-dev.txt` | The five packages the engine and its tests use, for a local install |
| `requirements.lock` | The same and all that they bring along, with hashes: what the workflow installs |
| `config/` | `settings.toml`, `sources.toml`, `syllabus.toml` |
| `state/state.json` | Created by the first live run, committed by the workflow |
| `feed/` | The app feed (`feed/v1`), written after each edition is sent and committed by the workflow: it is also the archive |
| `mobile/` | The [Android app](#android) (Flutter) |
| `sample_data/` | Fictional feeds and articles for offline runs and tests |
| `assets/` | Project logo (SVG and PNG) |
| `tests/` | Pytest suite. External calls are mocked. |
| `.github/workflows/daily-briefing.yml` | Schedule, manual modes, state commit, app feed upload and push |
| `.github/save-state.sh` | Commits and pushes the state and the feed after a run, whatever was pushed meanwhile |
| `.github/workflows/app.yml` | Tests and builds of the Android app, and its trial on real Android systems |

<a id="stack"></a>

## The composing room · Tech stack

| Piece | What this repo uses |
|---|---|
| Language | Python **3.11+**. GitHub Actions installs **3.12**. |
| HTTP and parsing | `requests`, `feedparser`, `beautifulsoup4` (pinned in `requirements.txt`). No provider SDKs: OpenAI and Gemini are plain REST. |
| Tests | `pytest` (`requirements-dev.txt`). Unit tests mock every external call. |
| Packages | The workflow installs from `requirements.lock`: every package in one version, by its hash, so nothing new from PyPI runs beside the secrets. Nothing is updated by itself either: after a change in `requirements.txt` or `requirements-dev.txt`, and every few months, make the file again with the command in its first lines (`pip install uv` gets the tool; add `--upgrade` for newer versions of the packages that the five bring along), and run the tests with it. |
| Models | OpenAI `gpt-5.4-mini` (override with `OPENAI_MODEL`). Fallback `gemini-3.8-flash` (override with `GEMINI_MODEL`). Optional local [Ollama](#local-model). |
| Delivery | Telegram Bot API. Optional public channel. |
| PDF | Headless Chrome or Chromium, plus a Bengali font (Noto). `CHROME_PATH` picks the browser. |
| Schedule | `.github/workflows/daily-briefing.yml`. Optional free trigger on [cron-job.org](https://cron-job.org). |
| Config | TOML in `config/`. Secrets only from the environment. |

Model ids and the prices in [Cost](#cost) came from third-party trackers and could not be confirmed on the vendors' own pages from the build environment. Check [OpenAI pricing](https://openai.com/api/pricing), the [OpenAI models docs](https://platform.openai.com/docs/models), [Gemini pricing](https://ai.google.dev/gemini-api/docs/pricing), and [Gemini rate limits](https://ai.google.dev/gemini-api/docs/rate-limits) before you rely on them.

<a id="pdf"></a>

## The late edition · Scheduled runs, manual runs, and the PDF

| Run | Limit | What it sends |
|---|---|---|
| Scheduled (08:00) | Once per day. Re-runs never duplicate. | The daily edition |
| Manual `live` (Run workflow) | **Unlimited** | An **extra edition** ("🔄 অতিরিক্ত আপডেট") with stories that are **new since the last edition** |

- A story is never sent twice. If nothing new has turned up, a manual run sends nothing; its log says "Nothing new for an extra edition".
- A manual run before 08:00 does not stop the scheduled edition. That one then carries only what is new.
- If an earlier edition today was interrupted, a manual run finishes delivering it first.
- **Cost.** A manual run only analyses *new* articles. Each one is still a few OpenAI calls (about **$0.01–0.10**, depending on how much is new).
- Locally: `python -m app run --manual`.

**The PDF**

- Headless Chrome or Chromium renders the same notes. GitHub-hosted runners have Google Chrome. The workflow installs `fonts-noto-core` so Bengali renders.
- It is sent **after** all text messages, per subscriber, and tracked like a message. A retry sends only what is missing. If the file is gone on a later run, it is rebuilt from saved state.
- Best effort. If it cannot be made (no browser, font problem), the text edition is still sent and the run log and state record `pdf_error`.
- No PDF is sent with a failure notice.
- Turn it off with `python -m app run --no-pdf`. Point at a browser with `CHROME_PATH`.
- The PDF HTML escapes all article and model text. A Content-Security-Policy blocks scripts and external loads.

<a id="app"></a>

## The app edition · Feed and push notifications

For the [Android app](#android) (প্রাত্যহিক). Each run that sends an edition then:

1. writes the **feed** (`python -m app feed`): `feed/v1/editions/<date>.json` for each edition (extra editions: `<date>-m1.json` …), `feed/v1/latest.json` (the newest daily edition, which the app opens on) and `feed/v1/index.json` (the archive, newest first, with a few headlines each). They are committed with the state. An edition goes in once its sending has started, so one subscriber whose Telegram send keeps failing doesn't hold it back; an edition built early and held for 08:00 never goes in before then.
2. asks **jsDelivr**, the app's second address, to forget its old copies of the changed files; it would keep them for up to 12 hours.
3. uploads `feed/` to **Cloudflare Pages**, once set up: `https://<project>.pages.dev/v1/latest.json`.
4. sends one **push notification** (`python -m app push`) to the FCM topic every app install subscribes to, once the feed with the edition is online: uploaded in step 3, or committed to this repository.

Until each part is set up, it is skipped and the Telegram edition is unaffected: without the Cloudflare settings the feed is only committed; without the Firebase secret there is no push. A failed upload or push never fails the run.

**What the feed holds.** Exactly what the Telegram edition shows, each part labelled as there: `facts` (from the report, with the `prelims` flag), `claims` (the model's summary of what somebody said, not verified), `why_it_matters` and `written_points` (AI analysis), `gk` (background knowledge from the model, outside the report), the sources' links, the MCQs (`answer` is the option's index; `basis` `gk` marks a general-knowledge question) and, on Fridays, the weekly revision. `notes` and `labels` carry the Bengali wording to show with each part. The text comes from news articles and an AI model: **the app must show it as plain text, never as HTML or Markdown**. Only http(s) links from the app's own feed records are included.

**What it never holds.** Subscribers, delivery records, runs or anything else from the state: `feed` reads `state/state.json` only (never the encrypted subscriber file) and never writes the state.

**The archive.** The committed `feed/` is the archive: the state keeps an edition's stories for `state.retention_days` (14 days), so the first run writes the last 14 days. A file is updated if its content changes during the 2 days after its date and then stays as written. A file whose content would not change is not touched.

**Correct an edition by hand.** Change its file in `feed/v1/editions/`, set `"rev": 2` in it (`3` the next time), run `python -m app feed` and commit `feed/`. A file whose `rev` is above 1 is never written over, and its new `hash` in the index makes every phone fetch it again. Friday's revision and the month's PDF take the corrected texts too. If the command ends with an error (code 4), a file isn't in the index and the app won't show it: the log names the file and says why (broken JSON, a `key` or `date` that isn't its name's, or a `rev` in quotation marks). Your text stays as it is, the rest is written, and the morning's run doesn't stop for it. If your push is refused because a run has saved its state meanwhile, run `git pull --no-rebase`; when that reports conflicts in `index.json` or `latest.json`, run `python -m app feed` once more, which makes both anew, then commit and push.

**Tell the installed apps something.** An optional file `config/app.json` goes into the index as `app`: another address for the feed (`bases`), the page to share (`share_url`), the newest version and where to get it (`android`), and a short notice for the front page (`notice`). [`app/app_config.py`](app/app_config.py) shows the format. Only the owner's own addresses are accepted, there and in the app. A part that is not valid is left out and named in the run's warnings.

**Set up Cloudflare Pages (free).**

1. Create a free Cloudflare account. Note your **Account ID** (dashboard → *Workers & Pages*, right-hand column).
2. *My Profile → API Tokens → Create Token → Custom token*: permission **Account · Cloudflare Pages · Edit**, for your account only. Copy the token.
3. In GitHub (Step 4): secret `CLOUDFLARE_API_TOKEN`; variables `CLOUDFLARE_ACCOUNT_ID` and `CF_PAGES_PROJECT` (a name such as `bcs-daily-feed`: lowercase letters, digits and dashes; it becomes `bcs-daily-feed.pages.dev`).
4. The next delivered edition (or a `live` run) creates the project and uploads the feed. The run log prints the address.

**Set up push notifications (Firebase Cloud Messaging, free).** Not needed today: the app sets its own morning notification and contains no Firebase. These steps are for a later version of it that does.

1. [console.firebase.google.com](https://console.firebase.google.com) → *Add project*. Add an Android app with the app's package name (the app build needs its `google-services.json`).
2. *Project settings → Service accounts → Generate new private key*. Paste the **whole** downloaded JSON into the GitHub secret `FIREBASE_SERVICE_ACCOUNT`, then delete the file. Never commit it.
3. Optional variable `FCM_TOPIC` (default `daily`): the topic the app subscribes every install to.
4. Run the workflow in **`test-push`** mode: FCM validates the message for the latest edition and the key (`validate_only`). Nothing reaches any phone.

The push goes out once per edition: from the run whose feed step first adds today's edition (`output/feed-result.json` lists it under `created`), after the feed was uploaded or committed. If both fail, the next run still publishes the edition, but no notification is sent for it; the app shows it when opened. A send is repeated only when the connection was never made or Google answers busy or a server error (as FCM advises), so a lost reply can't notify anyone twice. On Android it uses the notification channel `daily_briefing`; a new briefing notification replaces the previous one, and FCM keeps it for 12 hours for a phone that is offline.

<a id="android"></a>

## The pocket edition · Android app

**প্রাত্যহিক** (Prattohik, "daily") is a Flutter app in [`mobile/`](mobile) for Android 7 and later. It has the day's stories, a daily quiz marked by the preliminary test's rule, the weekly and monthly revision, a searchable archive, saved stories and questions, an A4 PDF of any edition, a morning notification and an optional evening reminder. It is free, works offline, and has no account, advertising or analytics.

**Where its news comes from.** Only from the feed above: this repository (`raw.githubusercontent.com`), then jsDelivr's copy of it, then `bcs.shahriarahmed.net` once that is set up. The newest editions are bundled, so there is something to read before the first download.

> **Keep this repository public, under this name.** Its address is built into the app. If the repository is renamed, made private or deleted, installed phones stop getting new editions.

**The morning notification.** The phone keeps an alarm of its own for 08:05 Dhaka time. From 08:06 a background check fetches the edition, and its first headline takes the place of the alarm's text. Neither needs a server. Phones that save battery aggressively can hold both back; the app's help page says what to change.

**Folders**

| Path | Purpose |
|---|---|
| `mobile/lib/core/` | Bengali numbers, dates and search, every word the app says (`strings.dart`), the owner's addresses (`links.dart`) |
| `mobile/lib/data/` | Models, the feed client, the sync, the database, settings |
| `mobile/lib/domain/` | Rules without a screen: marking, the days in a row, revision |
| `mobile/lib/services/` | Notifications, background check, PDF, sharing |
| `mobile/lib/ui/` | Theme, shared pieces, pages |
| `mobile/android/` | The Android project; `PdfMaker.kt` lays out the PDF |
| `mobile/legal/` | Privacy policy and contact page. `tool/legal.py` turns them into the app's copy and the web pages. |
| `mobile/design/` | The icon and, for Google Play, the feature graphic and the captions of the screenshots |
| `mobile/store/` | For Google Play: the listing's text, the declarations, the data safety form. For the Telegram channel: the post that brings the app. |
| `mobile/tool/` | `seed.dart` (bundled editions), `check_release.sh` (checks a finished APK or bundle), `phone/` (uses the app on a real Android system) |

**Work on it.** Flutter 3.50.4, then in `mobile/`: `flutter pub get`, `flutter test`, `flutter run`.

**Checks on GitHub.** [`app.yml`](.github/workflows/app.yml) runs on every change to `mobile/`: format, analysis and tests, then a release build, which it uses on emulators with Android 7, 11, 14, 16 and 17 from the first start to the next morning's notification, and on Android 14 with an ARM processor, the kind phones have. The run's artifacts hold a picture of every step. If an emulator's own system crashes, which is not the app's doing, a new one is used from the start, and the run shows a warning. To try only some steps of `mobile/tool/phone/tour.py`, add a line such as `Phone-steps: straight-in morning-alarm` to the commit message.

**The signing key.** Android takes an update only if it is signed with the same key as the installed app, so there is one key for the app's whole life. It is **not** in this repository. Keep it and its password in two safe places; without them the app can never be updated. The build reads `mobile/android/key.properties` (ignored by git) or four environment variables (`BCS_KEYSTORE_FILE`, `BCS_KEYSTORE_PASSWORD`, `BCS_KEY_ALIAS`, `BCS_KEY_PASSWORD`). Without the key it makes a trial app, which installs beside the real one.

**The key on GitHub.** Only needed to build releases there. Whoever can push a branch decides what the workflows do on it, and all of them can read the repository's own secrets. So the key goes into an *environment* instead, which only `main` can use, each time with your approval. Once, in this order:

1. *Settings → Environments → New environment*, with the name `release`. If it is in the list already, open it: GitHub makes a missing one by itself, but without any protection.
2. Tick *Required reviewers* and enter yourself. Leave *Prevent self-review* off, since it is you who starts a release. *Save protection rules*.
3. Under *Deployment branches and tags* choose *Selected branches and tags* and add the branch `main`, nothing else.
4. Only then add the two under *Environment secrets*: `BCS_KEYSTORE_BASE64` (the output of `base64 -w0 bcs-app-signing.p12`) and `BCS_KEYSTORE_PASSWORD`. If they are under *Settings → Secrets and variables → Actions* from before, delete them there.

**Release a new version**

1. Raise `version:` in `mobile/pubspec.yaml`. The number after the `+` must be higher than in every version handed out before.
2. In `mobile/`, run `dart run tool/seed.dart ../feed/v1` to bundle the newest editions. Commit both. (The tests have editions of their own and stay as they are.)
3. *Actions → Android app → Run workflow* on the branch `main`, with *release* on. After the checks the run waits for you: *Review deployments*, `release`, *Approve and deploy*. With that, the code that is on `main` gets the key, so first look at what has changed there. The artifact `signed-app` holds the APK to hand out and the bundle for Google Play. If the build stops with *Too Many Requests* (429), a download server was busy: *Re-run jobs → Re-run failed jobs*. On your own computer: `flutter build apk --release --target-platform android-arm,android-arm64 -P compact-libs=true --split-debug-info=build/symbols`, then `tool/check_release.sh APK "$(cat android/certificate.sha256)"`; the bundle is `flutter build appbundle --release --split-debug-info=build/symbols`, checked in the same way.
4. Post the APK in the Telegram channel (a ready text is in [`channel-post.md`](mobile/store/channel-post.md)), then name the version and the post's address in `config/app.json`. The installed apps offer the update. Once the app is on Google Play, name its page there instead.

**A crash in a phone's log.** To save a megabyte, the app doesn't carry the names of its own code. They are in the artifact `symbols-…` of the run that built it (kept 90 days for a release, so save it with the APK), or in `build/symbols` on your own computer. With the log's stack trace in `trace.txt`: `grep -v isolate_instructions trace.txt | flutter symbolize -d app.android-arm64.symbols`, on a 32-bit phone `app.android-arm.symbols`. The `grep` takes out a line at which Flutter 3.50.4 fails.

**Google Play.** At the first upload Google makes a signing key of its own. Give it ours before anybody gets the app from there, or phones that have the APK can't update from Play, and it can't be changed later. How is told in step 2 of "Order of work for the store" in [`listing-and-declarations.md`](mobile/store/listing-and-declarations.md#order-of-work-for-the-store).

**What only you can do**

| When | What | Why |
|---|---|---|
| At once | Keep the signing key and its password in two safe places, neither of them online | Without them no update can ever be made |
| Before sharing it widely | Use the app for three mornings on a real phone, best a Xiaomi, Realme or Tecno | Some makers' battery savers hold back the 08:05 notification, and only a real phone shows it |
| Before the first release on GitHub | Make the environment `release` and put the key into it (*The key on GitHub*, above) | Among the repository's own secrets, code from any branch could use the key, and it can't be changed for the app's whole life |
| Soon | Set up Cloudflare Pages ([above](#app)) with the address `bcs.shahriarahmed.net` | The app already asks there when GitHub and jsDelivr fail. GitHub may turn readers away when many share one internet address, as on mobile data |
| Before Google Play | Put the pages from `mobile/legal/` online, for example at `shahriarahmed.net/prattohik/privacy` and `/contact` | Google wants a public privacy policy and a contact page |
| Before Google Play | Ask Prothom Alo and The Daily Star for permission in writing, and switch off the two BBC feeds in `config/sources.toml` | Their terms of use ask for it. A publisher's complaint can take down the whole app |
| Google Play | Follow "Order of work for the store" in [`listing-and-declarations.md`](mobile/store/listing-and-declarations.md): the account, then 12 testers for 14 days | Google's rules for new personal accounts |
| When you like | Give the channel and the bot the name প্রাত্যহিক in Telegram ([how](#subscribers)) | The app, the daily message and its PDF already carry it |
| By 1 March 2027 | Register as a verified Android developer, with the app's package name and key | From 2027 on Android installs apps of unregistered developers only after a warning and a day's wait |

---

**IV · Circulation**

<a id="subscribers"></a>

## Circulation · Subscribers

The bot is public and sends the same edition to every subscriber. There is no fixed chat id and no always-on server.

**How someone joins**

1. Share `https://t.me/<your_bot>` anywhere. Anyone can join. Old invite links keep working too.
2. They open it in Telegram and press **Start**.
3. The bot reads new messages at its **next run** (a collection run every few hours, the morning run, or immediately if you run `subscribers`), adds them, and replies "✅ … যুক্ত করা হয়েছে".
4. From the next edition on, they receive the daily briefing. Someone who joins after today's edition went out gets tomorrow's.

**Commands:** `/start` join · `/stop` leave · `/help`. A person who **blocks** the bot or deletes the chat is removed automatically. That never stops delivery to the others.

**Timing.** The bot only reads messages when the workflow runs (collection about every 4 hours, plus the morning run). Telegram keeps unread messages for **24 hours**, so a welcome can take a few hours. If someone did not get one, have them press Start again and run `subscribers` from the Actions tab.

**Groups.** Add the bot to a Telegram group and send `/start` (or `/start@your_bot`) there. The whole group counts as one subscriber.

**Limits, speed, and privacy**

- **No subscriber limit** (`telegram.max_subscribers = 0`). Set a number to cap it. `require_invite_code = true` admits only the invite link.
- **Delivery.** Each part of the edition goes to everyone in turn (part 1 to all, then part 2, …), in parallel (`send_workers`, 8), capped at `max_messages_per_second` (25), under Telegram's free broadcast limit of about 30 messages a second. The PDF is uploaded once and then re-sent by file id. An edition is about **8–10 messages**, so expect roughly **1,000 subscribers in 6–7 minutes** after 08:00. The last people get it a little later than the first. Several thousand subscribers still fit in the job's 90-minute limit but use more Actions minutes. Far beyond that, Telegram's paid broadcast option would be needed.
- **Welcomes are not instant.** Messages are read only when the workflow runs. An always-on bot (a webhook on a free serverless host) would reply at once, but needs a separate server. A channel avoids the wait entirely.
- State stores each subscriber's chat id, first name (so you can see who joined), join and leave time, and per-edition delivery status. Nothing else. All of it is kept encrypted in `state/state.private.enc` (see [Security and privacy](#security)). Per-message delivery details are dropped once an edition is fully delivered, to keep the file small.
- **Who is subscribed:** run `subscribers` (count and the newest 30, masked) or `status`. **To remove someone:** ask them to send `/stop`. A person who blocks the bot, or a group that removes it, is dropped automatically at the next delivery. (The list is encrypted, so it isn't edited by hand.) **To close the bot:** set `require_invite_code = true` and a `BOT_INVITE_CODE` secret. Existing subscribers stay.

**A public Telegram channel (recommended for a large audience).** A channel post reaches any number of readers at once, with no rate limits. People join instantly, and the channel keeps a searchable archive.

1. In Telegram: **New Channel** → name it (for example "প্রাত্যহিক: বিসিএস দৈনিক ব্রিফিং") → **Public** → pick a link, for example `t.me/bcs_daily_brief`.
2. Channel → **Administrators** → **Add Admin** → search your bot (`@BCSNWZ_bot`) → allow **Post Messages**.
3. GitHub → Settings → Secrets and variables → Actions → **Variables** → `TELE_CHANNEL_ID` = `@bcs_daily_brief`.

From the next edition, every message, quiz, and PDF also goes to the channel, and the welcome message links to it. Private-chat delivery continues (`telegram.dm_subscribers = true`). Set that to `false` to post only to the channel. If posting fails (the bot is not an admin), subscribers still get their editions. The error is in the run log and the owner's report.

**Another name for the channel or the bot.** Change only the name people see: the channel's under **Edit**, the bot's in **@BotFather** with `/setname`. Keep the addresses `t.me/BCSDailyNews` and `@BCSNWZ_bot`: the app's links, its update notices and `TELE_CHANNEL_ID` all use them. The name on the message and the PDF is `NAME` in [`app/render.py`](app/render.py).

**The owner.** Technical failure notices ("a run crashed") and a **weekly health report** (Fridays) go only to `telegram.owner_chat_id` (your chat; better, the `TELE_OWNER_CHAT_ID` secret, which overrides it and keeps your id out of the public files and logs), never to subscribers. The report lists the week's delivery times, GitHub's start delays, failed runs, estimated OpenAI cost, subscriber changes, failing sources, the last collection, static-GK coverage, the stories readers voted most useful, and quiz accuracy. If a whole edition cannot be built (all sources down, both AI providers out, or no story passed), subscribers get the short "couldn't make today's briefing" notice, once a day. **An edition without a story is never sent and never counts as delivered**: the day stays open, and later runs try again (up to `schedule.max_runs_per_day` failed runs, until `schedule.deliver_until`). An extra edition (`live`) with nothing new sends nothing.

**Delivery is tracked per subscriber.** If sending fails for one person, the others are unaffected. The next run sends that person only the messages they are missing. The edition is marked delivered once every active subscriber has it.

<a id="cost"></a>

## The rate card · Cost and free-tier limits

Measured over 6–21 November 2026: about **$0.15 a day** (≈ $4.50 a month). With daytime collection the morning run screens more candidates (up to 160, 4 screening calls) and analyses up to 18. Static GK may take a second round, and Fridays add the weekly MCQs. The GK and answer-key checks go to Gemini's free tier when its key is set (otherwise they are 2–4 more OpenAI calls). Expect **about $0.18–0.25 a day**. Repeated prompt prefixes are billed at OpenAI's cached-input rate, which the cost estimate counts.

Daily usage: about 20–30 model requests ≈ **80–160k input (about 40% billed at the cached rate) + 20–40k output tokens** (Bengali output, plus hidden "reasoning" tokens on newer models, billed as output). The ten builds of 24 November–3 December 2026 used 17–25 requests, 80–136k input and 19–34k output tokens: **$0.13–0.21** each. The edition is built once, so the number of subscribers does not change the AI cost.

| Model (primary) | Price per 1M tokens (in / out)* | Per day | Per month |
|---|---|---|---|
| `gpt-5.4-nano` | $0.20 / $1.25 | ~$0.05–0.07 | **~$1.5–2 (≈ ৳180–260)** |
| `gpt-5.4-mini` (default) | $0.75 / $4.50 | ~$0.17–0.26 | **~$5–8 (≈ ৳600–1,000)** |
| Gemini fallback (free tier) | free | 0 | 0 |

\*Third-party snapshots from mid-2026, at ≈ ৳120/US$. Verify on <https://openai.com/api/pricing>. Dry runs cost about one day's usage each. The overview range of **US$2–8 (≈ ৳250–1,000)** is the spread from the cheaper model to the default.

**See the real numbers.** Every run logs `llm_usage` (requests and tokens per provider) and `estimated_openai_cost_usd` in its JSON summary, and saves them in `state/state.json` under `runs`. Compare with OpenAI's **Usage** page.

**How spending is bounded**

- OpenAI is prepaid. With auto-recharge off, spend cannot exceed the credit you added.
- Each provider is capped at `llm.max_calls_per_run` (36) requests per run, retries included.
- When OpenAI credit runs out, the run continues on Gemini's free tier. A Gemini project without billing refuses requests over quota (HTTP 429), and the app makes a partial edition. Nothing upgrades to a paid plan automatically.
- To go back to **৳0**, remove the `OPENAI_API_KEY` secret (or set `provider = "gemini"`). The app then runs on Gemini only.

| Service | What's used | Free allowance (verify yourself) |
|---|---|---|
| GitHub Actions, public repository | ~21 gate ticks, ~5 collections, ~10–35 min of briefing work, and an overnight wait of up to ~10 h a day | Free and unmetered for public repositories (standard runners); 500 MB artifact storage |
| GitHub Actions, private repository (GitHub Free) | the same without the overnight wait (it switches itself off) → ~1,100–1,800 min/month | 2,000 min/month |
| Gemini Developer API (Free tier) | only on fallback days | Per-model RPM/RPD limits per project; resets at midnight Pacific time |
| Telegram Bot API | about 8–10 messages per subscriber per edition, plus replies | Free (about 1 msg/s per chat, handled automatically; about 30 msg/s overall) |
| News feeds | a few HTTP requests a day | Free, subject to each publisher's terms |

<a id="providers"></a>

## Wire services · AI providers

`config/settings.toml`:

```toml
[llm]
provider = "openai"              # primary
fallback_providers = ["gemini"]  # tried in order; [] to disable
check_provider = "gemini"        # check calls go here first (a second model)
openai_model = "gpt-5.4-mini"
gemini_model = "gemini-3.8-flash"
```

**When the run switches to Gemini.** Each provider has its own call budget, spacing, and retries. OpenAI is switched off **for the rest of that run** (and Gemini takes over) when:

- the prepaid credit is exhausted (`429 insufficient_quota`),
- the key is rejected or the model id is unknown (401/403/404),
- it keeps failing after its retries (outage, 5xx, timeouts),
- it hits the per-run call budget.

**Second-model checks.** The static-GK blind check and audit and the MCQ answer-key check go to `llm.check_provider` (Gemini) first when its key is set, so a different model reviews what the first one wrote. That is not a fallback: the footer does not change, and if Gemini is unavailable those calls go to OpenAI (unless OpenAI's last calls of the run are needed for the quizzes: then that check is skipped). If Gemini's check replies are unusable or keep failing with temporary errors, the remaining check calls of that run go to OpenAI first, but Gemini stays available as the fallback if OpenAI fails.

Short per-minute rate limits are waited out and retried on OpenAI first. If OpenAI returns unusable output for one request, that single request is retried on Gemini, and OpenAI stays in use. The next day's run tries OpenAI again.

The same rules, drawn as a wire.

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'primaryColor': '#F4EFE6', 'primaryTextColor': '#1C1917', 'primaryBorderColor': '#6B4F3A', 'lineColor': '#6B4F3A', 'secondaryColor': '#E7D7C1', 'tertiaryColor': '#F7F3EB'}}}%%
flowchart TD
    oa["OpenAI, the primary"] -->|"credit exhausted"| gem["Gemini for the rest of this run"]
    oa -->|"key rejected, or unknown model"| gem
    oa -->|"outage past retries"| gem
    oa -->|"per-run call cap"| gem
    oa -->|"per-minute limit"| pause["Wait, then retry on OpenAI"]
    oa -->|"one unusable answer"| once["Retry that one request on Gemini"]
    gem -->|"Gemini also unavailable"| halt["Partial edition, or a failure notice"]
```

**What readers see.** If a fallback was used, the edition footer says so ("…বিকল্প মডেল দিয়ে করা হয়েছে"). The fact checks (verbatim quotes, numbers present in the article, MCQ validation) apply identically to every model's output. If both providers are unavailable, you get the usual partial edition or failure notice. Nothing is invented.

**Other combinations.** Gemini only: `provider = "gemini"`, `fallback_providers = []`, or simply do not set `OPENAI_API_KEY`. OpenAI only: `LLM_FALLBACK=none`. A local model can be primary or fallback. See below.

---

**V · The back shop**

<a id="setup"></a>

## Setting the type · Getting started

Allow about **20–30 minutes**. Do the steps in order. The cloud workflow does not need your computer. Local install is under [Usage](#usage).

### Step 0 — Public or private?

Both work. Subscribers' Telegram chat ids and first names are **never committed in plain text**: the workflow keeps them in `state/state.private.enc`, encrypted, and `state/state.json` (reading history, editions, schedule) holds no personal data. Put your own chat id in the `TELE_OWNER_CHAT_ID` **secret** rather than in `config/settings.toml`, which is public. Credentials are never committed either way.

- **Public** (recommended): GitHub Actions minutes are free, which the **overnight wait** that makes 08:00 delivery reliable depends on ([Step 7](#step-7)). Anyone can read the code and the news history.
- **Private** (**Settings → General → Danger Zone → Change repository visibility**): the code and history stay hidden, but the free plan has 2,000 Actions minutes a month, so the overnight wait switches itself off and 08:00 depends on a tick landing near 08:00 or on the [external trigger](#exact-0800-with-a-free-external-trigger-recommended).

If the repository was public **before** the encryption was switched on (December 2026), the history up to then still holds the old plain-text subscriber list. Removing it needs a history rewrite on every branch (for example `git filter-repo --replace-text` with the old chat ids and names, which cleans every file, not only `state/`), then a force-push, which only the owner should decide on; making the repository private hides it too.

### Step 1 — Put the code on the default branch

GitHub only runs **scheduled** workflows from the repository's **default branch** (`main`).

- If this code is on another branch, open a pull request into `main` and merge it. If `main` does not exist yet, create it from that branch: **Code → branch dropdown → View all branches → New branch** (name `main`, source = the code branch). Then set it as default under **Settings → General → Default branch**.
- If you protect `main` with rules that block direct pushes, the workflow cannot commit state. Either allow `github-actions[bot]` to bypass, or do not protect `main` (this is a personal repo).

### Step 2a — Create an OpenAI API key (primary model, prepaid)

1. Go to <https://platform.openai.com/>, sign in, open **Settings → Billing**, and **add prepaid credit**. US$5–10 lasts about 1–4 months. You need a card that works for international online payments.
2. **Turn auto-recharge OFF.** Then the most you can ever spend is the credit you added. When it runs out, OpenAI refuses requests and the app switches to Gemini.
3. Optional extra guard: **Settings → Limits** → set a monthly budget and an email alert.
4. **API keys → Create new secret key.** Copy it (it starts with `sk-`). That value is `OPENAI_API_KEY`.
5. **Check the model and price.** The default in `config/settings.toml` is `gpt-5.4-mini`. A cheaper option is `gpt-5.4-nano`. Those ids, and the prices in [Cost](#cost), were taken from third-party trackers and could not be confirmed on OpenAI's site from the build environment. Check <https://openai.com/api/pricing> and <https://platform.openai.com/docs/models>. To change the model without editing code, set the repository variable `OPENAI_MODEL` (Step 4). If the price differs, update `openai_usd_per_million_input` / `output` so the logged cost estimate stays right.
6. Data use: OpenAI states API inputs are not used for training by default. Only public news text is sent.

### Step 2b — Create a Gemini API key (free fallback)

1. Go to **Google AI Studio → API keys**: <https://aistudio.google.com/apikey> and sign in.
2. Click **Create API key**. Prefer **a new Google Cloud project with no billing account**.
   - Projects **without** billing stay on the **Free** tier. When the free quota runs out, requests fail with HTTP 429 and this app produces a partial edition. It never pays.
   - Linking billing moves the project to a paid tier. Do not link billing unless you intend to pay.
3. Copy the key. You will paste it into GitHub in Step 4.
4. **Check the model.** The default is `gemini-3.8-flash` (`config/settings.toml`). Third-party pricing summaries from October 2026 list it as free-tier eligible, but **this could not be confirmed against Google's own pages from the build environment**. Open <https://ai.google.dev/gemini-api/docs/pricing> and <https://ai.google.dev/gemini-api/docs/rate-limits> and confirm:
   - the model shows "Free of charge" in the Free Tier column, and
   - its free requests-per-day limit is comfortably above ~40. On a normal day Gemini gets only the 3–6 check calls, but if OpenAI fails it serves the whole run (at most 36 requests).

   If it is not, choose a free Flash or Flash-Lite model and set `GEMINI_MODEL` (Step 4).
5. Privacy: on the free tier, Google states prompts and responses may be used to improve its products. The app only sends public news text, never personal data.

### Step 3 — Create the Telegram bot

1. In Telegram, open **@BotFather** → `/newbot` → choose a name and a username ending in `bot` (for example `bcs_daily_brief_bot`).
2. BotFather replies with a **token** like `123456789:AAH…`. That is `TELE_BOT_TOKEN`. Treat it like a password.
3. Optional but recommended: in BotFather, `/setcommands` → your bot → paste:

   ```
   start - ব্রিফিং চালু করুন
   stop - ব্রিফিং বন্ধ করুন
   help - সাহায্য
   ```

4. The bot is **public**: anyone who opens `https://t.me/<your_bot_username>` and presses **Start** is subscribed, with no limit on numbers. To make it private, set `require_invite_code = true` (and optionally `max_subscribers`) under `[telegram]` in `config/settings.toml`, and add a `BOT_INVITE_CODE` secret: 8–64 characters of `A-Z a-z 0-9 _ -`. Then only `https://t.me/<your_bot_username>?start=<your_invite_code>` works.

There is no chat id to look up. The bot learns who to send to when people press **Start**. See [Subscribers](#subscribers).

### Step 4 — Add GitHub secrets and optional variables

Repository → **Settings → Secrets and variables → Actions**.

**Secrets** → **New repository secret**:

| Name | What to put |
|---|---|
| `OPENAI_API_KEY` | Key from Step 2a (primary model) |
| `GEMINI_API_KEY` | Key from Step 2b (free fallback) |
| `TELE_BOT_TOKEN` | Token from Step 3 |
| `BOT_INVITE_CODE` | Only if you close the bot (Step 3). Ignored while it is public. |
| `TELE_OWNER_CHAT_ID` | Recommended: your own numeric Telegram chat id, for crash notices and the weekly owner report. As a secret it stays out of the public files and logs; once it is set, clear `telegram.owner_chat_id` in `config/settings.toml` (not before: with no owner chat at all, crash notices go to every subscriber). |
| `STATE_KEY` | Recommended. A long random value (20+ characters) used to encrypt the subscriber file. **Keep a copy outside GitHub**: secrets can't be read back, and without the key the list can't be opened. Without it the key is derived from `TELE_BOT_TOKEN`, and every run logs a warning: anyone who ever got the token could decrypt every committed copy. Comma-separated values are all tried; the first one encrypts, and the next run that saves re-encrypts the file with it. **Changing the bot token**: first add the old token after the current value (`<your STATE_KEY>,<old token>`), or, while `STATE_KEY` isn't set, set it to `<new random value>,<old token>`; a value shaped like a bot token only ever decrypts, never encrypts. Otherwise the subscriber list can't be opened. **Changing `STATE_KEY`**: put the new value first and keep the old one after it. Remove an old value only once a `status` run, started after a `collect` or briefing run has saved the state, shows `"subscriber_file": "encrypted with the current key"`. |

Optional, on the **Variables** tab:

| Name | What it overrides |
|---|---|
| `OPENAI_MODEL` | `llm.openai_model` |
| `GEMINI_MODEL` | `llm.gemini_model` |
| `TELE_CHANNEL_ID` | Public channel that also receives every edition (`@name`) |
| `TELE_OWNER_CHAT_ID` | Also accepted as a variable, but variables show in the public logs: prefer the secret above |
| `OVERNIGHT_WAIT` | `off` stops the overnight wait, `on` forces it on a private repository (see Step 7) |

You can run with one AI key. Without `OPENAI_API_KEY` the app uses Gemini only (free). Without `GEMINI_API_KEY` it uses OpenAI only (no fallback).

Secrets are masked in logs. This app also redacts them from its own messages. Names only: never commit a `.env` or paste a live key into the repo. `.env.example` lists the same names with placeholders.

### Step 5 — Enable GitHub Actions

1. **Settings → Actions → General → Actions permissions**: "Allow all actions and reusable workflows", or at least the GitHub-authored actions this workflow uses (`actions/checkout`, `actions/setup-python`, `actions/upload-artifact`).
2. Same page, **Workflow permissions**: the default ("Read repository contents") is enough. The workflow requests `contents: write` itself, and nothing else.
3. Open the **Actions** tab. If GitHub shows "Workflows aren't being run on this repository", click **I understand… enable them**.

### Step 6 — Verify with manual runs, in this order

**Actions → Daily BCS briefing → Run workflow** → pick a **mode** → **Run workflow**.

| # | Mode | What it proves | Uses quota / sends? |
|---|---|---|---|
| 1 | `offline` | Code, tests, and rendering work | No API calls, nothing sent |
| 2 | `verify-sources` | Each feed is reachable, allowed by `robots.txt`, and parses | Fetches feeds only |
| 3 | `check-model` | Both keys work and both model ids exist | 1 metadata call each (no generation, no cost) |
| 4 | `subscribers` | You (and friends) open the bot and press **Start**. This run registers you, sends a welcome, and lists who is subscribed | Welcome replies only |
| 5 | `test-telegram` | Delivery works for every subscriber | 1 test message per subscriber |
| 6 | `dry-run` | Full real pipeline. Download the artifact to read the edition. The summary shows tokens and estimated cost | ~11 OpenAI calls (≈ $0.05–0.25), **nothing sent**, saved state untouched |
| 7 | `live` | The real thing | Sends an edition (text + PDF) to every subscriber and commits state. Run it **as often as you like**: each manual run sends whatever is new since the last edition |

After `verify-sources`, edit `config/sources.toml`: set `enabled = false` for any source that does not show `OK`, and update its `verification` note. See [News sources](#sources).

<a id="step-7"></a>

### Step 7 — Let the schedule run

**How 08:00 delivery works.** GitHub's built-in timer is unreliable. On this repository scheduled runs started **4–6 hours late** in November and **13–22 hours late** in December, by a different amount every time, so no cron time can be trusted to land near 08:00. The workflow therefore fires many cheap **ticks** (21 cron lines) and lets each one decide what to do when it finally starts.

Each tick first runs a tiny **gate** (`app/schedule_gate.py`). It takes a few seconds, needs no `pip install`, and reads the saved state and the Dhaka clock:

| Dhaka time when the tick actually starts | Today's edition | What happens |
|---|---|---|
| 21:00 (the evening before) – 07:15 | not sent | **overnight wait**: the `wait` job sleeps on GitHub's runner until **07:15**, then the briefing job builds the edition with the morning's news and sends it at **08:00** |
| 07:15–08:00 | not sent | **build** now (or use the built edition), wait in the job, send at **08:00** |
| 08:00–22:00 | not sent | **send** now, building first if needed (the fallback) |
| any other time, or already sent, or 5 failed runs today | — | collect the feeds if due, otherwise nothing |

The rows above, drawn as the desk clock.

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'primaryColor': '#F4EFE6', 'primaryTextColor': '#1C1917', 'primaryBorderColor': '#6B4F3A', 'lineColor': '#6B4F3A', 'secondaryColor': '#E7D7C1', 'tertiaryColor': '#F7F3EB'}}}%%
flowchart TD
    tick["A tick starts"] --> gate{"Dhaka time, and today's edition"}
    gate -->|"21:00 to 07:15, not sent"| wait["Wait job sleeps until 07:15"]
    wait -->|"every 2-2.5 h until then"| relay["Hand over to a fresh run, collect the feeds"]
    relay --> wait
    wait -->|"07:15"| build["Build, wait, send at 08:00"]
    gate -->|"07:15 to 08:00, not sent"| build
    gate -->|"08:00 to 22:00, not sent"| send["Send now"]
    gate -->|"otherwise"| collect["Collect feeds if due, else nothing"]
```

- **The overnight wait.** Any tick that lands between 21:00 and 07:15 starts it (before 22:00 only once today's edition is sent or given up; until then such a tick still sends today's), so the edition no longer depends on a tick landing near 08:00. In December every night had at least two such ticks. GitHub stops a job after 6 hours, so a long wait is split into equal legs of at most `schedule.max_sleep_minutes` (2 h 30 min): after each leg the job **hands over** (starts a fresh run of the workflow in `relay` mode and stops), and that run waits the next leg. Every hand-over also **collects the feeds**, which show only their newest ~10 items, so the night's news is read every couple of hours and the 07:15 build sees all of it. Waits only happen in that window and only while the edition is unsent, so the chain always ends at 07:15, and a job that woke without having waited at least 30 minutes never hands over. One wait runs at a time; a later tick's wait queues behind it as a backup, and a newer backup replaces an older one, which then shows as **cancelled** in the Actions list. That is expected.
- **Public repositories only.** Waiting keeps one GitHub runner busy for up to about 10 hours a night. On a public repository that costs nothing. On a private one it would use up the 2,000 free minutes a month within days, so the gate checks the repository's visibility and, when it isn't public, falls back to the old behaviour (build at the first tick after 05:00, send at 08:00 only if a tick lands within the hour before). The repository variable **`OVERNIGHT_WAIT`** overrides this: `off` stops overnight waits, `on` forces them.
- **Freshness.** The edition is built at **07:15**, so it carries the night's and the morning's news, and the wait until 08:00 happens in the same job.
- **Collecting through the day.** Feeds only show their newest ~10–60 items, so reading them once a morning missed most of the day's news. A tick with no other work runs `collect` (feeds into state, no AI calls) when the last collection is at least `schedule.collect_every_hours` (4) old. Those runs also read new `/start` messages, so welcomes go out within a few hours.
- The edition is still sent **at most once per day**. The briefing job always reads the latest saved state (not the commit it was queued with), so a late or queued run cannot send it twice.
- A persistent failure stops after `schedule.max_runs_per_day` (5) failed runs. A built edition gets twice that many tries to go out. A build after an overnight wait that crashes is reported to the owner at once.
- The gate writes a notice on every tick, for example `WAIT: overnight wait: a job waits until the build time (07:15), then builds and sends at 08:00 [tick '37 21 * * *' started 22:02 UTC (04:02 local), …]`, and the wait job writes how long it waits and what it does next (`BUILD NOW`, `HAND OVER`, or `stop`). Runs record GitHub's lag in `state.json` (`schedule.days`).
- Check that hand-overs work with the manual mode **`test-relay`**: it waits 20 seconds, then starts a `status` run (which changes nothing). If that `status` run appears under Actions, hand-overs work.
- **Branches.** Modes that send to Telegram or change the saved state (`live`, `deliver`, `collect`, `subscribers`, `test-telegram`, `relay`) run only on the default branch; on another branch the run stops with an error. Test a branch with `offline`, `dry-run`, `status`, or `test-relay`, which use their own concurrency groups and never hold up or replace a run on `main`.
- Times and limits live in `config/settings.toml` under `[schedule]`.

With GitHub alone, the briefing now arrives at 08:00 whenever a tick lands between 21:00 and 07:15 and GitHub's API accepts the hand-over. If neither happens, it arrives on the first tick after 08:00. **The free external trigger below is still the most exact option**, and it needs no waiting job. Manual and API-started runs are not delayed the way scheduled ones are.

If you sent a manual edition before the scheduled one and nothing new has appeared since, the scheduled run does not message anyone.

### Exact 08:00 with a free external trigger (recommended)

[cron-job.org](https://cron-job.org) is free and fires on the minute. It calls GitHub's API to start the workflow in `deliver` mode. That run builds the edition (or uses the one already built), waits until 08:00, and sends it.

1. **Create a GitHub token that can only start this workflow.**
   - GitHub → your avatar → **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**.
   - Name: `bcs-08-trigger`. Expiration: 1 year (set a reminder to renew).
   - **Repository access → Only select repositories → `fr-ost/NEWSPAPER-ANALYZER`** (this repository).
   - **Permissions → Repository permissions → Actions: Read and write**. Leave everything else as "No access".
   - Generate, then copy the token (it starts with `github_pat_`).
2. **Create the timer at cron-job.org.** Sign up (free), then **Create cronjob**:
   - **URL:** `https://api.github.com/repos/fr-ost/NEWSPAPER-ANALYZER/actions/workflows/daily-briefing.yml/dispatches` (use the repository's current name; if you rename it, update this URL)
   - **Schedule:** every day at **07:15**, time zone **Asia/Dhaka**. The run builds the edition with the morning's news (3–5 minutes), then waits and sends it at 08:00. If an overnight wait is already building it, the run queues behind it and does nothing.
   - **Advanced → Request method:** `POST`
   - **Headers:**
     - `Authorization`: `Bearer github_pat_…your token…`
     - `Accept`: `application/vnd.github+json`
     - `X-GitHub-Api-Version`: `2022-11-28`
   - **Request body:** `{"ref":"main","inputs":{"mode":"deliver"}}`
   - Save, then use **Test run**. GitHub returns **204 No Content** when it works, and a `deliver` run appears under Actions. That run does nothing if today's edition was already sent, so testing is safe.
3. The GitHub ticks and the overnight wait stay as backups. If cron-job.org is down, they still send the edition.

The token can only start or read workflow runs in this one repository. It cannot read your code or secrets. If it leaks, delete it under Developer settings and make a new one.

GitHub does not guarantee when scheduled runs start. Here they start hours late. If you need the briefing right now, run `live` manually. A re-run of the *scheduled* job never sends a duplicate. *Manual* runs send extra editions with only new stories.

### Setup checklist

- [ ] Repository **public** (free minutes for the overnight wait) or **private** (Step 0)
- [ ] Code merged into the **default branch** (`main`)
- [ ] OpenAI credit added, **auto-recharge off**, API key created; model id and price checked
- [ ] Gemini key created in a project **without billing**; the model's free-tier status confirmed on Google's pricing page
- [ ] Telegram bot created
- [ ] Secrets `OPENAI_API_KEY`, `GEMINI_API_KEY`, `TELE_BOT_TOKEN` added, and `BOT_INVITE_CODE` if the bot is closed
- [ ] You and your friends opened the bot and pressed **Start**
- [ ] Actions enabled
- [ ] Manual runs: `offline` → `verify-sources` (and adjust `sources.toml`) → `check-model` → `subscribers` → `test-telegram` → `dry-run` → `live`
- [ ] Next morning: the briefing arrives and a `state: run for …` commit appears
- [ ] Optional, for the app: Cloudflare Pages set up (`CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, `CF_PAGES_PROJECT`) and `FIREBASE_SERVICE_ACCOUNT` added; a `test-push` run passes

<a id="configuration"></a>

## Standing type · Configuration

Secrets and overrides come from the environment. Nothing secret belongs in `config/` or in git. `.env` is git-ignored. Copy `.env.example` to `.env` for local runs and fill it in there.

| Variable | Kind | Role |
|---|---|---|
| `OPENAI_API_KEY` | Secret | Primary model. Prepaid credit. Keep auto-recharge off. |
| `GEMINI_API_KEY` | Secret | Free-tier fallback. Use a Google Cloud project with no billing. |
| `TELE_BOT_TOKEN` | Secret | Bot token from @BotFather. |
| `BOT_INVITE_CODE` | Secret | Optional. 8–64 of `A-Z a-z 0-9 _ -`. Required only when `require_invite_code` is true. |
| `OPENAI_MODEL` | Variable | Overrides `llm.openai_model`. |
| `GEMINI_MODEL` | Variable | Overrides `llm.gemini_model`. |
| `LLM_PROVIDER` | Variable | `openai`, `gemini`, `ollama`, or `mock`. |
| `LLM_FALLBACK` | Variable | Comma-separated provider list, or `none` to disable fallback. |
| `OLLAMA_MODEL` | Variable | Local model name. Default in config: `qwen2.5:7b-instruct`. |
| `OLLAMA_BASE_URL` | Variable | Default `http://localhost:11434`. |
| `TELE_CHANNEL_ID` | Variable | `@channel` that also receives the edition. |
| `TELE_OWNER_CHAT_ID` | Secret (a variable also works) | Owner chat for crash notices and the Friday report. As a secret it stays out of the public logs; once it is set, clear `telegram.owner_chat_id` in `config/settings.toml` (not before: without any owner chat, crash notices go to every subscriber). |
| `CHROME_PATH` | Variable | Browser binary for the PDF. |
| `BCS_STATE_PATH` | Variable | Override the state file path. |
| `BCS_OUTPUT_DIR` | Variable | Override the output directory. |
| `BCS_CONFIG_DIR` | Variable | Override the config directory. |
| `RUN_INTEGRATION` | Variable | Set to `1` to opt in to live integration tests. |

Non-secret behaviour (story counts, rubric, schedule, filters) lives in `config/settings.toml`. The full key table is in [Configuration reference](#config-reference).

<a id="usage"></a>

## The city desk · Usage

### Running locally

Only needed for development or testing.

```bash
git clone <your repo url>
cd NEWSPAPER-ANALYZER                              # the folder git creates
python3.12 -m venv .venv && source .venv/bin/activate   # Windows: .venv\Scripts\activate
pip install -r requirements.txt -r requirements-dev.txt

python -m pytest                       # unit tests, all mocked
python -m app run --offline            # sample edition, no keys → output/edition-*.txt

cp .env.example .env                   # then fill in real values; never commit .env
set -a; source .env; set +a            # load into the shell (bash/zsh)
python -m app verify-sources
python -m app check-model
python -m app subscribers              # after pressing Start in the bot
python -m app test-telegram
python -m app run --dry-run            # real feeds + OpenAI (Gemini fallback), never sends
python -m app status                   # summary of state/state.json
```

Do not run `python -m app run`, `subscribers`, or `test-telegram` locally *and* in Actions. Each has its own copy of the state file, so they would disagree about deliveries and subscribers, and they would compete for the same Telegram updates.

### Commands and modes

| Command | Effect |
|---|---|
| `python -m app run` | Register new subscribers, build today's edition, and deliver it (text + PDF). No-op if today's edition was already delivered. Skips building (no model calls, no cost) when nobody has subscribed. |
| `python -m app run --hold` | Prepare today's edition and hold it until `edition.delivery_time` (08:00). If 08:00 is at most `schedule.max_wait_minutes` (60) away, it waits and sends on time; otherwise a later run sends it. After 08:00 it sends at once. Used by scheduled runs and `deliver`. |
| `python3 -m app.schedule_gate check` | What a scheduled tick would do now. Standard library only. Reads `state/state.json`. Add `--now 2026-10-31T01:45:00+00:00` to try another time. |
| `python3 -m app.schedule_gate sleep` / `wake --slept N` | The overnight wait job's two steps: sleep until the build time (in equal legs of at most `max_sleep_minutes`), then decide `go` / `handover` / stop. Both take `--now`. |
| `python -m app run --manual` | Extra edition with whatever is new since the last one. Any number of times. The workflow's manual `live` mode uses this. |
| `python -m app run --no-pdf` | Do not create or send the PDF. |
| `python -m app run --dry-run` | Real feeds and a real model. **Never sends.** Uses `output/dry-run-state.json` (fresh each time), so production state is untouched. |
| `python -m app run --dry-run --from-saved-state` | A dry run from a copy of the saved state (its public part: no subscribers). It previews the next edition as the 08:00 run would pick it: stories already sent stay out and the weekly caps hold. Once the day's edition is out, it previews the next day's. The workflow's `preview` mode. |
| `python -m app run --offline` | Bundled fictional sample data and the mock model. No network, no keys. Implies `--dry-run`. |
| `python -m app run --date 2026-10-24` | Override the edition date (testing). |
| `python -m app run --provider openai\|gemini\|ollama\|mock` | Use only that provider (no fallback). |
| `python -m app collect` | Read the feeds into state and answer `/start`. No AI calls. Scheduled ticks between briefings do this. |
| `python -m app subscribers` | Read new `/start` and `/stop` messages now, reply, and list active subscribers. |
| `python -m app test-telegram` | Same registration step, then one test message to each subscriber. |
| `python -m app verify-sources` | Live check of every configured feed. Exit code 1 if an enabled feed fails. |
| `python -m app check-model` | Confirms each configured model id works with its key. Not proof of credit or quota. `--provider openai\|gemini\|ollama` checks one. |
| `python -m app status` | Last edition, events by status, source health, last run. |
| `python -m app notify-failure` | Send a crash notice unless this run already reported one. The workflow calls this. |
| `python -m app feed` | Write the app feed (`feed/v1`) from the saved state, and its report (`output/feed-result.json`). Reads only `state/state.json`; never saves the state. `--dir` writes elsewhere. |
| `python -m app push` | Push notification for today's edition that the last `feed` added (needs `FIREBASE_SERVICE_ACCOUNT`). `--validate-only`: FCM checks the latest edition's message; nothing is sent. |
| `python -m app -v` before a command | Verbose logs. |

Exit codes: `0` success, dry run, or already delivered; `1` failed; `2` failed but a failure notice was already sent to Telegram; `3` configuration error; `4` (`feed` only) all is written, but a broken file of the archive isn't in the index.

Workflow modes (`workflow_dispatch` on **Daily BCS briefing**): `offline`, `dry-run`, `preview`, `live`, `deliver`, `subscribers`, `test-telegram`, `collect`, `verify-sources`, `check-model`, `status`, `test-relay`, `test-push`, and `relay` (started by the workflow itself). `dry-run` and `preview` never send. `deliver` is the on-demand path used by the external 07:15 trigger (`python -m app run --hold`). `test-push` checks the app's push setup without sending (see [the app edition](#app)). Only `offline`, `dry-run`, `preview`, `verify-sources`, `check-model`, `status`, `test-relay`, and `test-push` run on a branch other than the default one.

<a id="state"></a>

## The morgue · State, persistence, and recovery

`state/state.json` (schema version 2) records processed articles (canonical URL, content hash, publication and retrieval times), event groups, per-stage status (`new → selected/maybe/rejected → analysed/analysis_rejected/failed → included`), stored analyses, attempt counts and last error, editions (status, partial flag, MCQs, every Telegram chunk with message id and sent time), the last successful edition, source health, and the last 30 runs.

- **Atomic writes:** temp file → fsync → rename. The previous version is kept as `state.json.bak` during a run.
- **Validation on startup:** malformed records are dropped individually. A corrupt file is preserved as `state.json.corrupt-<time>` and recovered from the backup, or, as a last resort, a fresh state is started and the run log says so.
- **Migration:** older schemas are upgraded in steps (v1 → v2 added subscribers). A file from a **newer** schema is never overwritten. The run stops instead.
- **Subscribers:** chat id, first name, type (private/group), active/inactive, join/leave time, plus the last processed Telegram `update_id` so no `/start` is handled twice. In the workflow the subscriber list and the per-edition delivery records (keyed by chat id) are stored encrypted in `state/state.private.enc` and committed together with `state.json`, which keeps a stub with counts and the file's SHA-256. If the encrypted file is missing or can't be decrypted, the run stops without writing anything. Local runs keep one plain file unless `BCS_ENCRYPT_PRIVATE=1` is set.
- **Idempotent delivery:** an edition is rendered once and its chunks saved *before* sending. For each subscriber, each chunk's Telegram message id is saved as soon as Telegram confirms it. An edition is marked `delivered` only when **every active subscriber** has **all** chunks. The PDF counts as the last item. A retry sends each person only what they are missing. The scheduled edition for a date is never sent twice. Manual extra editions are stored as `<date>-m1`, `-m2`, … and never repeat a story.
  - Residual risk: if the runner dies in the instant between Telegram accepting a message and the state write, that one chunk could be sent twice on retry. Telegram has no idempotency key to prevent this.
- **Git:** the workflow commits `state/state.json` and `state/state.private.enc` in one commit with the workflow token (`contents: write` only). If something was pushed while the run was working (a merge, an edition corrected by hand), it puts the state on top of that, writes the feed again and tries for about five minutes (`.github/save-state.sh`). If `state/` itself was changed there too, it **stops without overwriting** newer state and keeps this run's state in the workflow artifact. It never force-pushes. A `concurrency` group (`bcs-briefing-state`) ensures only one run touches state at a time.
- **If a state commit fails,** the edition was still delivered (or saved in the artifact), the job turns red, and GitHub emails you. The next run can't know that the edition is out and would send it again: [disable the workflow](#schedule-off), commit the state files from the artifact, and enable it again.
- Old records are pruned after `retention_days` (14). Editions are pruned after 30 days. Compact per-edition digests used by the weekly and monthly revisions are kept for `revision.keep_days` (40), so those revisions never depend on pruned article text and never contain anything that was not already checked and sent.

To **reset** everything: delete `state/state.json` and `state/state.private.enc` and commit. The next run starts fresh (with no subscribers until people press Start again), so it may re-send stories it had already shown you.

<a id="logs"></a>

## The copy desk · Logs and troubleshooting

- **Actions → Daily BCS briefing → a run → `briefing` job:** step-by-step logs. The "Run" step prints a JSON summary (`outcome`, `stories`, `mcqs`, `partial`, `llm_calls`, `errors`).
- **Artifacts** (bottom of the run page, kept 7 days): `output/edition-<date>.txt` (exactly what was sent), `edition-<date>.json`, `run-result.json`, and the state file.
- **`status` mode** (or `python -m app status`): last edition, events by status, per-source health, last run errors.
- **Email:** GitHub emails the repository owner when a scheduled run fails. Subscribers get a short, non-technical Telegram notice.

| Symptom | Likely cause / fix |
|---|---|
| `Telegram rejected request (401)` | Wrong `TELE_BOT_TOKEN` |
| Briefing arrives but no PDF | Check the run log for `PDF could not be created` / `pdf_error`. Usually no Chrome, or the font step failed. The text edition is unaffected. |
| Run says `no_subscribers` / "No subscribers yet" | Nobody has pressed Start, or their Start is older than 24 h. Open the bot, press Start, run `subscribers`. |
| Someone pressed Start but got no welcome | Replies only happen at the next run. Run `subscribers`. "❌ আমন্ত্রণ লিংক… সঠিক নয়" means `require_invite_code` is on and they used the plain bot link. |
| "সদস্যসংখ্যা পূর্ণ" reply | A `max_subscribers` cap was reached. Raise it, or set `0` for no limit. |
| `A webhook is set for this bot` | Another tool set a webhook. Open `https://api.telegram.org/bot` + your token + `/deleteWebhook` once. |
| A subscriber marked inactive unexpectedly | They blocked the bot or left the group. They can open the bot and press Start again. |
| `Provider openai disabled for this run: … credit exhausted` | Prepaid OpenAI credit is used up. Today ran on Gemini. Add credit when you want OpenAI back. |
| `OpenAI rejected credentials` / `OpenAI model unavailable` | Bad `OPENAI_API_KEY`, or the model id is wrong or retired. Fix the secret or set `OPENAI_MODEL`. Gemini covers the run meanwhile. |
| `OpenAI request failed (400): … reasoning_effort` | That model does not accept the parameter. Set `openai_reasoning_effort = ""`. |
| Edition footer says "বিকল্প মডেল" was used | OpenAI was unavailable for part of the run. Check the log line `Provider openai disabled …`. |
| `Gemini model unavailable` | Model id retired or renamed. Set `GEMINI_MODEL` to a current free model. |
| `Gemini quota exhausted … limit: 0` | That model has no free quota for your project. Pick another model. |
| `Gemini rejected credentials` | Bad or revoked `GEMINI_API_KEY`. |
| `Source X failed: HTTP 403` / `robots.txt disallows` | The publisher blocks automated access. Disable that source. |
| `Source X failed: Malformed feed` | Feed URL is wrong or has moved. Re-verify. |
| Many stories ⚠️ excerpt-only | The site blocks article pages or renders with JavaScript. Acceptable, or set `fetch_articles = false`. |
| No briefing at 08:00 | Scheduled run delayed or skipped by GitHub, workflow not on the default branch, or Actions disabled. Check the Actions tab and run `live`. |
| `state/ changed on the remote too` | Someone edited the state while a run was going. Disable the workflow, then put the run's state (in its artifact) in place by hand. Never force-push. |
| Exit code 3 / "Configuration error" | Typo in `config/*.toml`. The message names the key. |

<a id="schedule-off"></a>

## Stopping the presses · Disabling the schedule

- **Pause:** Actions → *Daily BCS briefing* → **⋯** (top right) → **Disable workflow**. Re-enable the same way.
- **Remove the schedule but keep manual runs:** delete the `schedule:` block (the `schedule:` line and all its `- cron:` lines) in `.github/workflows/daily-briefing.yml`.
- **Stop completely:** delete the workflow file, and optionally revoke the OpenAI and Gemini keys and the bot (BotFather → `/revoke`).

GitHub automatically disables schedules in **public** repositories after 60 days without activity. The daily state commit counts as activity.

<a id="local-model"></a>

## The local press · Switching to a local model

All AI calls go through `app/llm/base.py`.

- `LLMProvider.generate_raw(request) -> str` is the only thing a provider implements. It maps failures to `QuotaExhaustedError`, `RateLimitError`, `TransientLLMError`, `PermanentLLMError`, `ModelUnavailableError`, or `InvalidResponseError`.
- `LLMClient` adds the call budget, spacing, retries, backoff, and JSON parsing for every provider.
- Prompts, validation, grounding, and rendering do not care which provider produced the JSON.

**Ollama** (included, experimental, not tested against a real Ollama server):

```bash
ollama pull qwen2.5:7b-instruct          # any instruction model that follows JSON well
export LLM_PROVIDER=ollama OLLAMA_MODEL=qwen2.5:7b-instruct
python -m app run --dry-run              # check quality before going live
```

GitHub-hosted runners **cannot reach a model on your computer**. Options:

1. Run the pipeline on your own machine on a schedule (cron / Task Scheduler) with `python -m app run`. The machine must be on at 08:00. Stop the GitHub workflow so the two do not keep separate state.
2. Register your machine as a **self-hosted runner** (free) and change `runs-on` to `self-hosted`. Same requirement: the machine must be on.

Small local models are weaker at the strict JSON and Bengali instructions. The grounding checks discard more of their output, so expect more partial editions. Compare with a `--dry-run` first.

**Another provider:** add a module under `app/llm/` with a `generate_raw` implementation and one branch in `build_provider()` in `app/llm/__init__.py`. Nothing else changes.

<a id="testing"></a>

## Proofs · Testing

```bash
python -m pytest
```

The default pytest options skip tests marked `integration`. A fixture blocks real HTTP, so unit tests cannot spend OpenAI credit or Gemini quota, or message Telegram. The scheduled workflow runs this suite before each live run. If the tests fail, no briefing is sent and you are notified.

<details>
<summary>What the proofs cover</summary>

Coverage includes feed parsing with malformed items, missing, invalid, and future dates, invalid URLs, duplicate detection, extraction failure and excerpt-only rules, the scoring rubric, malformed model output, unsupported facts and numbers, MCQ schema and answer-index validation, HTML escaping and chunking, Telegram retries and plain-text fallback, Gemini and OpenAI 429/404/5xx classification (including OpenAI `insufficient_quota`), the OpenAI → Gemini fallback chain (credit exhausted, bad key or model, outage, invalid output, both exhausted, a mid-run switch that still completes an edition, cost estimate), retry limits and the call budget, state corruption, backup recovery, migration, and newer-schema refusal, quota exhaustion mid-run with resumption, interrupted delivery resuming without duplicates, failure-notice de-duplication, low-relevance days without padding, dry-run behaviour, secret redaction in logs, and subscribers: public joining, invite-code checks, `/stop`, the optional cap, parallel delivery to 40 subscribers with one PDF upload, blocked users, group commands, malformed updates, per-subscriber delivery and resumption, and "no subscribers spends no quota".

</details>

**Live integration tests** (opt-in, real network; 1 model lookup and 1 Telegram `getMe`; no message is sent):

```bash
RUN_INTEGRATION=1 GEMINI_API_KEY=… TELE_BOT_TOKEN=… python -m pytest -m integration
```

<a id="security"></a>

## The legal notice · Security and privacy

- **No secrets in the repository.** Credentials come only from environment variables and GitHub Secrets. `.env` is git-ignored. `.env.example` holds placeholders.
- **Subscriber data** (chat ids, first names, delivery records) is kept in `state/state.private.enc`, encrypted with Fernet (AES-128 + HMAC-SHA256, the `cryptography` package) under a key from the `STATE_KEY` secret or, without it, derived from `TELE_BOT_TOKEN` (scrypt). `state/state.json` holds only counts. A state that refers to an encrypted file that is missing or can't be decrypted stops the run and is never overwritten, so a wrong key can't wipe the list. Code from before the encryption (after a revert, say) reads the public file as a state with no subscribers and leaves the encrypted file alone; once the encryption code is back, the records it wrote are merged into the encrypted list, the more recently changed record winning per person. It can't remove people it doesn't know, so anyone who subscribed earlier and sent /stop meanwhile has to send it again. Never put an old `state.json` back next to `state.private.enc`: it would also bring back old editions and schedule records. Public Actions logs show subscribers masked (`R… #101`: first letter, last three digits) with their join date only. The bot is public, so anyone can subscribe. Their data is never shown to other subscribers. When an invite code is used, it is compared in constant time and redacted from logs like the other secrets.
- **No secrets in logs.** The OpenAI and Gemini keys travel in headers, never URLs. A logging filter redacts credentials from every log line. urllib3 debug logging (which would print Telegram's token-bearing URL) is suppressed. The bot token is part of Telegram's request URL by their design, so it is never logged.
- **Web content is untrusted.** Article text is wrapped in delimiters the article cannot forge. The model is told to treat it as data, and the model has no tools. Its output is parsed as JSON and validated. URLs are stripped from model text, all text is HTML-escaped, and links only ever come from our own feed records. A hostile article can at worst get itself rejected.
- **Network hygiene.** Timeouts on every request, size caps (3 MB) on feeds and pages, `robots.txt` respected, honest user agent, no paywall or anti-bot bypass.
- **Least privilege.** The briefing job's token has `contents: write`, used solely to commit the state files and the app feed. The overnight wait job has `actions: write` only to start the next run of this workflow, and read access to the code. No force-push. The optional cron-job.org token is scoped to Actions on this one repository. The app's signing key belongs in the environment `release`, which only `main` can use and only with the owner's approval.
- **Data use.** OpenAI states API data is not used for training by default. On Gemini's free tier, Google may use prompts and responses to improve its products. Only public news text is sent to either.
- **PDF.** Article and model text is escaped. The document's Content-Security-Policy blocks scripts and external loads.
- **App feed and push.** The feed is public by design and holds only what the Telegram edition shows; it is written from `state/state.json` alone and never from the encrypted subscriber file. `CLOUDFLARE_API_TOKEN` reaches only the upload step and `FIREBASE_SERVICE_ACCOUNT` only the push step; neither is logged. The push signs a short-lived token request with the service-account key (RS256) and sends to Google's endpoints only, with timeouts and a response size cap.

<a id="config-reference"></a>

## The stylebook · Configuration reference

<details open>
<summary>The stylebook — config/settings.toml — every non-secret key</summary>

Edit and commit. Defaults below are the values in this repository.

| Key | Default | Meaning |
|---|---|---|
| `edition.max_stories` / `min_target_stories` | 8 / 5 | Target range. A ceiling, not a quota: below 5 the thin-day top-up looks for more, never under the score and relevance floors. `0` = no top-up. |
| `edition.min_story_score` | 70 | Stories below this (0–100) are never included. |
| `edition.timezone` / `delivery_time` | `Asia/Dhaka` / `08:00` | When the held edition is released. |
| `selection.min_syllabus_relevance` | 7 | Minimum syllabus relevance (0–10) from the full analysis. |
| `selection.maybe_min_priority` | 7 | "Maybe" items below this screening priority are dropped (6 on `sci_*`/`env_*` topics). |
| `selection.min_priority_normal` | 7 | Screening priority (0–10) a story needs for a normal slot. Priority 5–6 only fills a reserved subject's slot, and is analysed only on a topic that can fill one. |
| `selection.topup_min_priority` | 6 | On a thin day, screening priority from which more stories are analysed and can be picked (at most `min_priority_normal`). |
| `selection.max_stories_per_topic` | 1 | Stories per syllabus topic per edition. |
| `selection.max_stories_per_topic_week` | 4 | Stories per syllabus topic over the last 7 days, this edition included. Priority ≥ 9 is exempt. `0` = no cap. |
| `selection.max_stories_per_subject` | 3 | Stories per subject per edition. `0` = no cap. |
| `selection.reserve_subjects` | science_technology, bangladesh_affairs, environment_climate | One slot kept for each when a story of it scores ≥ `min_story_score`. Only `sci_*` topics fill the science slot. |
| `revision.weekly_day` | Friday | Weekly revision day (local). `""` = off. |
| `revision.weekly_stories` / `weekly_mcqs` | 10 / 10 | Size of the weekly revision: storylines (a story reported on several days is one entry; at most 2 per subject, a slot kept for science, environment and Bangladesh affairs) and MCQs. |
| `revision.monthly_pdf` | true | Previous month's PDF on the 1st. |
| `revision.keep_days` | 40 | Compact per-edition digests kept for the revisions. |
| `schedule.build_lead_minutes` | 45 | The edition is built this long before 08:00 (07:15). |
| `schedule.max_wait_minutes` | 60 | A run this close to 08:00 waits in the job and sends on time. |
| `schedule.overnight_from` | `21:00` | Ticks from this time the evening before start an overnight wait (public repositories; `""` = off; the `OVERNIGHT_WAIT` variable overrides). |
| `schedule.max_sleep_minutes` | 150 | Longest leg of an overnight wait (60-340). A longer wait is split into equal legs; each hands over to a fresh run, which also collects the feeds (GitHub stops jobs at 6 h). |
| `schedule.prepare_from` / `deliver_until` | `05:00` / `22:00` | Without the overnight wait, the first tick after 05:00 builds; an edition unsent at 22:00 is skipped. |
| `schedule.max_runs_per_day` | 5 | Failed runs today before ticks stop trying. |
| `schedule.collect_every_hours` | 4 | Collection between briefings (no AI calls). `0` = off. |
| `filters.exclude_url_paths` / `exclude_title_patterns` | sections list | Dropped before any AI call. |
| `edition.freshness_hours` | 36 | Items older than this are ignored or expire. |
| `edition.mcq_count` | 3 | MCQs per complete edition. |
| `collection.max_items_per_source` | 40 | Items kept from each feed. |
| `collection.max_feed_bytes` / `max_article_bytes` | 3 MB / 3 MB | Response size caps. |
| `collection.user_agent` | `BCSNewspaperBot/1.0 …` | Honest agent. Does not impersonate a browser. |
| `extraction.min_article_chars` | 600 | Below this, the body counts as unavailable → excerpt-only. |
| `extraction.max_article_chars` | 12000 | Text sent to the model is truncated here. |
| `extraction.min_excerpt_chars_for_analysis` | 220 | Below this, an excerpt-only story is skipped. |
| `screening.max_candidates` / `batch_size` | 160 / 40 | Candidates screened per run / per call. |
| `screening.max_candidates_per_source` | sciencedaily 8, bbc_science 8 | Newest candidates screened per run from these feeds alone. |
| `analysis.max_analyses_per_run` | 18 | Model calls for analysis per run. One each is kept for the best science and environment item. |
| `analysis.topup_max_analyses` | 10 | Most extra analysis calls on a thin day (3 per missing story), within `max_analyses_per_run`. `0` = none. |
| `analysis.max_attempts_per_story` | 3 | Then the story is abandoned. |
| `scoring.weights.*` | 0.30 / 0.25 / 0.20 / 0.15 / 0.10 | Rubric weights. Must sum to 1. |
| `llm.provider` | `openai` | Primary: `openai`, `gemini`, `ollama`, or `mock`. |
| `llm.fallback_providers` | `["gemini"]` | Tried in order. Override with `LLM_FALLBACK` (`none` disables). |
| `llm.check_provider` | `gemini` | Tried first for the check calls (static-GK check and audit, MCQ answer key), so a second model reviews the first. Only when its key is set and it is `llm.provider` or in `llm.fallback_providers`. `""` = normal order. |
| `llm.openai_model` | `gpt-5.4-mini` | Override with `OPENAI_MODEL`. |
| `llm.openai_reasoning_effort` | `""` | Optional `low` or `minimal` to cut reasoning tokens. Empty if the model rejects it. |
| `llm.openai_usd_per_million_input` / `cached_input` / `output` | 0.75 / 0.075 / 4.50 | Only for the logged cost estimate. |
| `llm.gemini_model` | `gemini-3.8-flash` | Override with `GEMINI_MODEL`. |
| `llm.ollama_model` / `ollama_base_url` | `qwen2.5:7b-instruct` / `http://localhost:11434` | Local provider. |
| `llm.max_calls_per_run` | 36 | Hard cap per provider, including retries. |
| `llm.min_seconds_between_calls` | 6 | Spacing for Gemini and Ollama. OpenAI uses its own 1.0 s spacing. |
| `llm.max_retries` / `max_retry_after_seconds` | 3 / 90 | Retries, and the longest per-minute wait that is honoured. |
| `telegram.max_message_chars` | 3800 | Chunk size. Telegram's limit is 4096. |
| `telegram.max_subscribers` | 0 | Cap on active subscribers. `0` = no limit. |
| `telegram.require_invite_code` | false | Only admit `/start` followed by `BOT_INVITE_CODE`. |
| `telegram.min_seconds_between_messages` | 1.1 | Pause between messages to the same chat. |
| `telegram.send_workers` | 8 | Parallel sends when there are many subscribers. |
| `telegram.max_messages_per_second` | 25 | Overall sending rate. Telegram allows about 30. |
| `telegram.channel_id` | `""` | Public channel. Or the `TELE_CHANNEL_ID` variable. |
| `telegram.dm_subscribers` | true | Also send to subscribers' private chats. |
| `telegram.owner_chat_id` | your chat | Crash notices and the weekly report. Better: the `TELE_OWNER_CHAT_ID` secret (this file is public). |
| `telegram.mcq_as_quiz` / `feedback_poll` | true / true | MCQs as quiz polls, and the "useful stories" poll. |
| `state.retention_days` / `max_run_history` | 14 / 30 | Pruning window, and how many runs are kept. |
| `output.dir` | `output` | Rendered editions. Git-ignored. Uploaded as a workflow artifact. |

</details>

<a id="credits"></a>

## The imprint · Credits

Built by **[Shahriar Ahmed](https://github.com/fr-ost)**, Co-Founder & COO of **[Unique Labs](https://www.uniquelabs.org)**.

[GitHub](https://github.com/fr-ost) · [Unique Labs](https://www.uniquelabs.org) · [shahriarahmed.net](https://shahriarahmed.net)

BCS syllabus topics follow the public BPSC syllabus. Confirm the current papers at [bpsc.gov.bd](https://bpsc.gov.bd). News stays with its publishers. This project reads public feeds and does not republish full articles.

<p align="center">
  <img width="100%" alt="End of the edition. A sepia and black rectangle. Shahriar Ahmed, Unique Labs." src="https://capsule-render.vercel.app/api?type=rect&color=0:6B4F3A,50:3E2723,100:1C1917&height=140&section=footer&text=END%20OF%20EDITION&fontSize=28&fontColor=F4EFE6&fontFamily=Georgia&fontAlignY=36&desc=Shahriar%20Ahmed%20%C2%B7%20Unique%20Labs&descSize=16&descAlignY=66&animation=fadeIn"/>
</p>
