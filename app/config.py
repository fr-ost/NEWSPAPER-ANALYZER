"""Configuration loading.

Non-secret settings live in ``config/settings.toml``. Secrets are read only
from environment variables and are never logged or written to disk.
"""

from __future__ import annotations

import os
import re
import tomllib
from dataclasses import dataclass, field
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CONFIG_DIR = PROJECT_ROOT / "config"

SUBJECTS: dict[str, str] = {
    "bangladesh_affairs": "বাংলাদেশ বিষয়াবলি",
    "international_affairs": "আন্তর্জাতিক বিষয়াবলি",
    "economy": "অর্থনীতি",
    "environment_climate": "পরিবেশ ও জলবায়ু",
    "science_technology": "বিজ্ঞান ও প্রযুক্তি",
    "foreign_policy_geopolitics": "পররাষ্ট্রনীতি ও ভূ-রাজনীতি",
    "constitution_governance": "সংবিধান ও সুশাসন",
    "awards_reports_indices": "পুরস্কার, প্রতিবেদন ও সূচক",
}

SCORE_CRITERIA = (
    "syllabus_relevance",
    "significance",
    "factual_density",
    "written_potential",
    "novelty",
)


class ConfigError(Exception):
    """Raised when configuration is missing or invalid."""


@dataclass(frozen=True)
class EditionConfig:
    timezone: str = "Asia/Dhaka"
    min_target_stories: int = 5
    max_stories: int = 8
    min_story_score: float = 55
    freshness_hours: int = 36
    mcq_count: int = 3
    # Local time (edition.timezone) when the scheduled edition is released.
    delivery_time: str = "08:00"


@dataclass(frozen=True)
class ScheduleConfig:
    """Scheduled-tick gate (see app/schedule_gate.py). Times are edition.timezone."""

    # Without the overnight wait: ticks earlier than this do nothing (the
    # morning's news isn't in yet); the first tick after it builds and holds.
    prepare_from: str = "05:00"
    # The edition is built this many minutes before delivery_time, so it
    # carries the morning's news; the job then waits and sends it on time.
    build_lead_minutes: int = 45
    # A run that finds the edition built (or builds it) this close to
    # delivery_time waits in the job and sends it on time instead of relying
    # on a later tick. Must be >= build_lead_minutes.
    max_wait_minutes: int = 60
    # Overnight wait (public repositories, whose Actions minutes are free): a
    # tick from this time on (local, the evening before) starts a job that
    # waits on GitHub's runner until the build time, so the edition no longer
    # depends on a late tick landing near delivery_time. "" turns it off; the
    # OVERNIGHT_WAIT repository variable ("off"/"on") overrides it.
    overnight_from: str = "21:00"
    # Longest wait in one job; a longer wait is split into equal legs, each
    # handed over to a fresh run that also collects the feeds. GitHub stops a
    # job after 6 hours.
    max_sleep_minutes: int = 150
    # Outside the briefing, a tick collects feeds (and reads /start messages)
    # when the last collection is at least this old. Feeds only show their
    # newest ~10 items, so one read a day missed most of the news. 0 = off.
    collect_every_hours: float = 4
    # A scheduled edition still unsent at this time is skipped for the day.
    deliver_until: str = "22:00"
    # Stop starting scheduled runs for the day after this many failed runs.
    max_runs_per_day: int = 5


@dataclass(frozen=True)
class CollectionConfig:
    max_items_per_source: int = 40
    max_feed_bytes: int = 3_000_000
    max_article_bytes: int = 3_000_000
    request_timeout_seconds: float = 20
    request_retries: int = 2
    user_agent: str = "BCSNewspaperBot/1.0"
    respect_robots_txt: bool = True


@dataclass(frozen=True)
class ExtractionConfig:
    min_article_chars: int = 600
    max_article_chars: int = 12_000
    min_excerpt_chars_for_analysis: int = 220


@dataclass(frozen=True)
class SelectionConfig:
    min_syllabus_relevance: float = 7
    maybe_min_priority: float = 7
    # Screening priority (0-10) a story needs for a normal slot; weaker ones
    # can only fill a reserved subject's slot (and get an analysis call only
    # on a topic that can fill one).
    min_priority_normal: float = 7
    max_stories_per_topic: int = 1
    # At most this many stories per topic over the last 7 days, this edition
    # included (0 = no cap); stories of priority 9 or more are exempt.
    max_stories_per_topic_week: int = 4
    # Balance: at most this many stories per subject (0 = no cap), and one
    # slot kept for each reserved subject when a good story exists.
    max_stories_per_subject: int = 3
    reserve_subjects: tuple[str, ...] = ("science_technology", "bangladesh_affairs")
    # Thin day (fewer than edition.min_target_stories pass): screened stories
    # of at least this priority that the rules above skip are analysed too, and
    # the edition is filled up to min_target_stories from them and from
    # stories the diversity caps held out (one more per topic, a looser weekly
    # cap). min_story_score and min_syllabus_relevance still apply.
    topup_min_priority: float = 6


@dataclass(frozen=True)
class RevisionConfig:
    # On this weekday (local time) the edition adds a weekly revision of the
    # past 7 days' must-remember facts and verified GK, plus extra MCQs:
    # weekly_stories storylines (a story reported on several days is one).
    weekly_day: str = "Friday"
    weekly_stories: int = 10
    weekly_mcqs: int = 10
    # On the 1st of each month the edition adds a PDF of the previous month.
    monthly_pdf: bool = True
    # Compact per-edition records kept for these summaries.
    keep_days: int = 40


@dataclass(frozen=True)
class FilterConfig:
    exclude_url_paths: tuple[str, ...] = ()
    exclude_title_patterns: tuple[str, ...] = ()


@dataclass(frozen=True)
class ScreeningConfig:
    max_candidates: int = 60
    batch_size: int = 60
    # Source id -> most candidates per run that come only from that feed (the
    # newest), so a high-volume feed cannot crowd out the others.
    max_candidates_per_source: dict[str, int] = field(default_factory=dict)


@dataclass(frozen=True)
class AnalysisConfig:
    max_analyses_per_run: int = 9
    max_attempts_per_story: int = 3
    # Extra analysis calls a thin day may spend on selection.topup_min_priority
    # stories (within max_analyses_per_run).
    topup_max_analyses: int = 10


@dataclass(frozen=True)
class LLMConfig:
    provider: str = "openai"
    # Tried in order when the primary provider is out of credit/quota or failing.
    fallback_providers: tuple[str, ...] = ("gemini",)
    # Tried first for check calls (static-GK check and audit, MCQ answer key) so
    # a second model reviews the first one's work; only if its key is set.
    # "" = the normal order.
    check_provider: str = "gemini"
    openai_model: str = "gpt-5.4-mini"
    openai_api_base: str = "https://api.openai.com/v1"
    openai_reasoning_effort: str = ""
    openai_min_seconds_between_calls: float = 1.0
    # Used only to estimate spend in run logs. Check https://openai.com/api/pricing
    openai_usd_per_million_input: float = 0.75
    openai_usd_per_million_cached_input: float = 0.075
    openai_usd_per_million_output: float = 4.50
    gemini_model: str = "gemini-3.8-flash"
    gemini_api_base: str = "https://generativelanguage.googleapis.com/v1beta"
    ollama_model: str = "qwen2.5:7b-instruct"
    ollama_base_url: str = "http://localhost:11434"
    temperature: float = 0.2
    max_output_tokens: int = 8192
    request_timeout_seconds: float = 120
    max_calls_per_run: int = 16
    min_seconds_between_calls: float = 6.0
    max_retries: int = 3
    backoff_base_seconds: float = 4.0
    backoff_max_seconds: float = 60.0
    max_retry_after_seconds: float = 90.0


@dataclass(frozen=True)
class TelegramConfig:
    api_base: str = "https://api.telegram.org"
    max_message_chars: int = 3800
    request_timeout_seconds: float = 30
    max_retries: int = 3
    disable_web_page_preview: bool = True
    # Nobody is added without pressing Start. 0 = no limit (a public bot).
    max_subscribers: int = 0
    # False: anyone may join with a plain /start (BOT_INVITE_CODE is ignored).
    require_invite_code: bool = False
    min_seconds_between_messages: float = 1.1
    # Delivery to many subscribers: parallel sends, capped overall below
    # Telegram's broadcast limit of about 30 messages per second.
    send_workers: int = 8
    max_messages_per_second: float = 25
    # Optional public channel ("@name" or numeric id) that also gets every
    # edition; the bot must be an admin there. Env TELE_CHANNEL_ID overrides.
    channel_id: str = ""
    # Also send editions to each subscriber's private chat.
    dm_subscribers: bool = True
    # The owner's chat id: technical failure notices and the weekly health
    # report go only here. Env TELE_OWNER_CHAT_ID overrides.
    owner_chat_id: str = ""
    # MCQs as Telegram quiz polls (tap an answer, see right/wrong at once).
    mcq_as_quiz: bool = True
    # A short "which stories were useful?" poll after each edition.
    feedback_poll: bool = True


@dataclass(frozen=True)
class StateConfig:
    path: str = "state/state.json"
    retention_days: int = 14
    max_run_history: int = 30


@dataclass(frozen=True)
class Secrets:
    """Credentials from the environment. ``repr`` never reveals values."""

    gemini_api_key: str = field(default="", repr=False)
    openai_api_key: str = field(default="", repr=False)
    telegram_bot_token: str = field(default="", repr=False)
    # Optional. When set, people can only subscribe via t.me/<bot>?start=<code>.
    bot_invite_code: str = field(default="", repr=False)
    # Optional. Key(s) for the encrypted subscriber file (app/privacy.py);
    # without it the key is derived from the bot token.
    state_key: str = field(default="", repr=False)
    # BCS_ENCRYPT_PRIVATE: keep subscribers in the encrypted side file. The
    # workflow sets it (and commits both files); local runs keep one plain file.
    encrypt_private: bool = False

    def redact(self, text: str) -> str:
        """Remove any secret value that leaked into ``text`` (e.g. an exception)."""
        values = [self.gemini_api_key, self.openai_api_key, self.telegram_bot_token, self.bot_invite_code]
        # STATE_KEY values are separated like app.privacy.Cipher does: commas or new lines.
        values += [v.strip() for v in re.split(r"[,\n]+", self.state_key) if v.strip()]
        for value in sorted(values, key=len, reverse=True):  # a longer secret may contain a shorter one
            if value and len(value) >= 6:
                text = text.replace(value, "***")
        return text


@dataclass(frozen=True)
class Settings:
    edition: EditionConfig
    schedule: ScheduleConfig
    collection: CollectionConfig
    extraction: ExtractionConfig
    selection: SelectionConfig
    filters: FilterConfig
    revision: RevisionConfig
    screening: ScreeningConfig
    analysis: AnalysisConfig
    weights: dict[str, float]
    llm: LLMConfig
    telegram: TelegramConfig
    state: StateConfig
    output_dir: Path
    config_dir: Path
    secrets: Secrets = field(default_factory=Secrets, repr=False)

    @property
    def invite_code(self) -> str:
        """The code /start must carry, or "" when the bot is open to everyone."""
        return self.secrets.bot_invite_code if self.telegram.require_invite_code else ""

    @property
    def state_path(self) -> Path:
        path = Path(self.state.path)
        return path if path.is_absolute() else PROJECT_ROOT / path


def _section(cls, data: dict, name: str):
    raw = data.get(name, {})
    known = {f for f in cls.__dataclass_fields__}
    unknown = set(raw) - known
    if unknown:
        raise ConfigError(f"Unknown keys in [{name}]: {sorted(unknown)}")
    return cls(**raw)


def _filters(data: dict) -> FilterConfig:
    raw = data.get("filters", {})
    unknown = set(raw) - {"exclude_url_paths", "exclude_title_patterns"}
    if unknown:
        raise ConfigError(f"Unknown keys in [filters]: {sorted(unknown)}")
    patterns = tuple(str(x) for x in raw.get("exclude_title_patterns", ()))
    for pat in patterns:
        try:
            re.compile(pat, re.I)
        except re.error as exc:
            raise ConfigError(f"Invalid [filters] title pattern {pat!r}: {exc}") from exc
    return FilterConfig(
        exclude_url_paths=tuple(str(x).lower() for x in raw.get("exclude_url_paths", ())),
        exclude_title_patterns=patterns,
    )


def _number(value: object) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _whole(value: object) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def validate_weights(weights: dict[str, float]) -> dict[str, float]:
    if set(weights) != set(SCORE_CRITERIA):
        raise ConfigError(
            f"[scoring.weights] must define exactly {list(SCORE_CRITERIA)}; got {sorted(weights)}"
        )
    for key, value in weights.items():
        if not isinstance(value, (int, float)) or value < 0:
            raise ConfigError(f"Weight {key} must be a non-negative number")
    total = sum(weights.values())
    if abs(total - 1.0) > 1e-6:
        raise ConfigError(f"Scoring weights must sum to 1.0 (got {total:.3f})")
    return {k: float(v) for k, v in weights.items()}


def load_settings(config_dir: Path | None = None, env: dict[str, str] | None = None) -> Settings:
    env = os.environ if env is None else env
    config_dir = Path(env.get("BCS_CONFIG_DIR") or config_dir or DEFAULT_CONFIG_DIR)
    path = config_dir / "settings.toml"
    try:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise ConfigError(f"Missing settings file: {path}") from exc
    except tomllib.TOMLDecodeError as exc:
        raise ConfigError(f"Invalid TOML in {path}: {exc}") from exc

    llm_raw = dict(data.get("llm", {}))
    # Environment overrides for model configuration (kept out of code).
    if env.get("GEMINI_MODEL"):
        llm_raw["gemini_model"] = env["GEMINI_MODEL"]
    if env.get("LLM_PROVIDER"):
        llm_raw["provider"] = env["LLM_PROVIDER"]
    if env.get("OPENAI_MODEL"):
        llm_raw["openai_model"] = env["OPENAI_MODEL"]
    if "LLM_FALLBACK" in env:
        value = env["LLM_FALLBACK"].strip().lower()
        llm_raw["fallback_providers"] = [] if value in ("", "none") else [x.strip() for x in value.split(",") if x.strip()]
    if env.get("OLLAMA_MODEL"):
        llm_raw["ollama_model"] = env["OLLAMA_MODEL"]
    if env.get("OLLAMA_BASE_URL"):
        llm_raw["ollama_base_url"] = env["OLLAMA_BASE_URL"]
    data["llm"] = llm_raw

    state_raw = dict(data.get("state", {}))
    if env.get("BCS_STATE_PATH"):
        state_raw["path"] = env["BCS_STATE_PATH"]
    data["state"] = state_raw

    if isinstance(data["llm"].get("fallback_providers"), list):
        data["llm"]["fallback_providers"] = tuple(data["llm"]["fallback_providers"])
    known = {"openai", "gemini", "ollama", "mock"}
    for name in (data["llm"].get("provider", "openai"), *data["llm"].get("fallback_providers", ())):
        if name not in known:
            raise ConfigError(f"Unknown LLM provider {name!r} (expected one of {sorted(known)})")
    if data["llm"].get("check_provider", "") not in known | {""}:
        raise ConfigError(f"llm.check_provider must be one of {sorted(known)} or empty")
    edition = _section(EditionConfig, data, "edition")
    if not (1 <= edition.max_stories <= 15):
        raise ConfigError("edition.max_stories must be between 1 and 15")
    if edition.mcq_count < 0:
        raise ConfigError("edition.mcq_count must be >= 0")
    if not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", edition.delivery_time):
        raise ConfigError("edition.delivery_time must be HH:MM (24-hour)")
    schedule = _section(ScheduleConfig, data, "schedule")
    for name in ("prepare_from", "deliver_until") + (("overnight_from",) if schedule.overnight_from else ()):
        if not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", getattr(schedule, name)):
            raise ConfigError(f"schedule.{name} must be HH:MM (24-hour)")
    if not schedule.prepare_from < edition.delivery_time < schedule.deliver_until:
        raise ConfigError("Need schedule.prepare_from < edition.delivery_time < schedule.deliver_until")
    if not (0 <= schedule.max_wait_minutes <= 90) or schedule.max_runs_per_day < 1:
        raise ConfigError("schedule.max_wait_minutes must be 0-90 and schedule.max_runs_per_day >= 1")
    if not (5 <= schedule.build_lead_minutes <= schedule.max_wait_minutes):
        raise ConfigError("schedule.build_lead_minutes must be at least 5 and at most schedule.max_wait_minutes")
    hh, mm = (int(x) for x in edition.delivery_time.split(":"))
    build_minute = hh * 60 + mm - schedule.build_lead_minutes
    if build_minute < 0:
        raise ConfigError("schedule.build_lead_minutes reaches back before midnight")
    build_hhmm = f"{build_minute // 60:02d}:{build_minute % 60:02d}"
    if schedule.overnight_from and build_hhmm <= schedule.overnight_from <= edition.delivery_time:
        raise ConfigError(f"schedule.overnight_from must be before the build time ({build_hhmm}) or after edition.delivery_time")
    if not (60 <= schedule.max_sleep_minutes <= 340):
        # >= 60: a leg is longer than half of it, and only a job that waited 30
        # minutes may hand over. <= 340: GitHub stops a job after 6 hours.
        raise ConfigError("schedule.max_sleep_minutes must be 60-340 (GitHub stops a job after 6 hours)")
    invite = env.get("BOT_INVITE_CODE", "").strip()
    if invite and not re.fullmatch(r"[A-Za-z0-9_-]{8,64}", invite):
        raise ConfigError("BOT_INVITE_CODE must be 8-64 characters of A-Z, a-z, 0-9, _ or - (Telegram start-link rules)")

    tg_raw = dict(data.get("telegram", {}))
    if env.get("TELE_CHANNEL_ID", "").strip():
        tg_raw["channel_id"] = env["TELE_CHANNEL_ID"].strip()
    if env.get("TELE_OWNER_CHAT_ID", "").strip():
        tg_raw["owner_chat_id"] = env["TELE_OWNER_CHAT_ID"].strip()
    data["telegram"] = tg_raw
    telegram = _section(TelegramConfig, data, "telegram")
    for name in ("channel_id", "owner_chat_id"):
        value = getattr(telegram, name)
        if value and not re.fullmatch(r"@[A-Za-z][A-Za-z0-9_]{3,31}|-?\d{3,20}", value):
            raise ConfigError(f"telegram.{name} must be @channelname or a numeric chat id")
    sel_raw = dict(data.get("selection", {}))
    if isinstance(sel_raw.get("reserve_subjects"), list):
        sel_raw["reserve_subjects"] = tuple(sel_raw["reserve_subjects"])
    data["selection"] = sel_raw
    selection = _section(SelectionConfig, data, "selection")
    unknown = [x for x in selection.reserve_subjects if x not in SUBJECTS]
    if unknown or selection.max_stories_per_subject < 0:
        raise ConfigError(f"selection.reserve_subjects must be subjects from {sorted(SUBJECTS)}; got {unknown}")
    if not _number(selection.min_priority_normal) or not 0 <= selection.min_priority_normal <= 10:
        raise ConfigError("selection.min_priority_normal must be a screening priority from 0 to 10")
    if not _whole(selection.max_stories_per_topic_week) or selection.max_stories_per_topic_week < 0:
        raise ConfigError("selection.max_stories_per_topic_week must be a whole number >= 0 (0 = no weekly cap)")
    if not _number(selection.topup_min_priority) or not 0 <= selection.topup_min_priority <= selection.min_priority_normal:
        raise ConfigError("selection.topup_min_priority must be a screening priority from 0 to selection.min_priority_normal")
    if not _whole(edition.min_target_stories) or not 0 <= edition.min_target_stories <= edition.max_stories:
        raise ConfigError("edition.min_target_stories must be a whole number from 0 to edition.max_stories")
    screening = _section(ScreeningConfig, data, "screening")
    caps = screening.max_candidates_per_source
    if not isinstance(caps, dict) or not all(_whole(v) and v >= 1 for v in caps.values()):
        raise ConfigError("screening.max_candidates_per_source must map source ids to whole numbers >= 1")
    analysis = _section(AnalysisConfig, data, "analysis")
    if not _whole(analysis.topup_max_analyses) or analysis.topup_max_analyses < 0:
        raise ConfigError("analysis.topup_max_analyses must be a whole number >= 0 (0 = no extra analyses on a thin day)")
    revision = _section(RevisionConfig, data, "revision")
    if revision.weekly_day not in ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", ""):
        raise ConfigError("revision.weekly_day must be a weekday name in English, or empty to turn it off")
    if telegram.max_subscribers < 0 or telegram.send_workers < 1 or not (0 < telegram.max_messages_per_second <= 30):
        raise ConfigError("telegram: max_subscribers >= 0, send_workers >= 1 and 0 < max_messages_per_second <= 30")

    output_dir = Path(env.get("BCS_OUTPUT_DIR") or data.get("output", {}).get("dir", "output"))
    if not output_dir.is_absolute():
        output_dir = PROJECT_ROOT / output_dir

    return Settings(
        edition=edition,
        schedule=schedule,
        collection=_section(CollectionConfig, data, "collection"),
        extraction=_section(ExtractionConfig, data, "extraction"),
        selection=selection,
        revision=revision,
        filters=_filters(data),
        screening=screening,
        analysis=analysis,
        weights=validate_weights(data.get("scoring", {}).get("weights", {})),
        llm=_section(LLMConfig, data, "llm"),
        telegram=telegram,
        state=_section(StateConfig, data, "state"),
        output_dir=output_dir,
        config_dir=config_dir,
        secrets=Secrets(
            gemini_api_key=env.get("GEMINI_API_KEY", "").strip(),
            openai_api_key=env.get("OPENAI_API_KEY", "").strip(),
            telegram_bot_token=env.get("TELE_BOT_TOKEN", "").strip(),
            bot_invite_code=env.get("BOT_INVITE_CODE", "").strip(),
            state_key=env.get("STATE_KEY", "").strip(),
            encrypt_private=env.get("BCS_ENCRYPT_PRIVATE", "").strip().lower() in ("1", "true", "yes", "on"),
        ),
    )
