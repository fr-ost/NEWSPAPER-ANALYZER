"""Shared fixtures. Every external API is faked: no test touches the network,
Gemini quota or a real Telegram chat (except tests marked ``integration``)."""

from __future__ import annotations

import json
from dataclasses import replace
from datetime import datetime, timezone
from pathlib import Path

import pytest

from app.__main__ import SAMPLE_DIR, offline_article_fetcher
from app.config import load_settings
from app.llm import build_client
from app.llm.mock import MockProvider
from app.pipeline import Pipeline
from app.sources import load_sources
from app.state import StateStore
from app.subscribers import MSG_ALREADY, MSG_BAD_CODE, MSG_FULL, MSG_HELP, MSG_STOPPED, MSG_WELCOME
from app.telegram_delivery import SendResult, TelegramError

REPLY_TEXTS = {MSG_WELCOME, MSG_ALREADY, MSG_BAD_CODE, MSG_FULL, MSG_STOPPED, MSG_HELP}

NOW = datetime(2026, 10, 23, 2, 0, tzinfo=timezone.utc)


@pytest.fixture(autouse=True)
def _isolated_env(monkeypatch):
    """The workflow's own settings never leak into tests (e.g. encryption)."""
    for name in ("BCS_ENCRYPT_PRIVATE", "STATE_KEY", "OVERNIGHT_WAIT", "REPO_VISIBILITY", "TICK_CRON", "GITHUB_OUTPUT"):
        monkeypatch.delenv(name, raising=False)


@pytest.fixture(autouse=True)
def _no_network(monkeypatch):
    """Fail loudly if any test tries a real HTTP request."""
    import requests

    def blocked(*args, **kwargs):
        raise AssertionError("Real network access attempted in a unit test")

    monkeypatch.setattr(requests.Session, "request", blocked)


def plain(settings):
    """Settings without quiz/feedback polls, the weekly revision and the owner
    report, so delivery-mechanics tests count only the edition's messages.
    tests/test_engagement.py covers those features."""
    return replace(
        settings,
        telegram=replace(settings.telegram, mcq_as_quiz=False, feedback_poll=False, owner_chat_id="", channel_id=""),
        revision=replace(settings.revision, weekly_day="", monthly_pdf=False),
    )


@pytest.fixture
def env_vars(tmp_path):
    return {
        "BCS_STATE_PATH": str(tmp_path / "state" / "state.json"),
        "BCS_OUTPUT_DIR": str(tmp_path / "output"),
        "GEMINI_API_KEY": "test-gemini-key-123456",
        "TELE_BOT_TOKEN": "123456:test-telegram-token",
    }


@pytest.fixture
def settings(env_vars):
    return plain(load_settings(env=env_vars))


@pytest.fixture
def full_settings(env_vars):
    """The real configuration, every feature on."""
    return load_settings(env=env_vars)


@pytest.fixture
def sources(settings):
    return load_sources(settings.config_dir)


def start_update(update_id: int, chat_id: int, text: str = "/start", chat_type: str = "private", name: str | None = None) -> dict:
    return {"update_id": update_id, "message": {"chat": {"id": chat_id, "type": chat_type, "first_name": name or f"User{chat_id}"}, "text": text}}


class FakeTelegram:
    """Fake Bot API. By default ``subscribers`` people have pressed Start.

    Edition messages are recorded in ``sent`` / ``sent_to``; replies to
    /start etc. go to ``replies`` and are not counted in ``calls``.
    ``fail_on`` holds 1-based edition-message call numbers that fail;
    chats in ``gone`` behave as if they blocked the bot.
    """

    def __init__(self, fail_on: set[int] | None = None, permanent: bool = False, subscribers: int = 1, gone=(), updates=None):
        self.updates = list(updates) if updates is not None else [start_update(i + 1, 101 + i) for i in range(subscribers)]
        self.sent: list[str] = []
        self.sent_to: list[tuple[str, str]] = []
        self.replies: list[tuple[str, str]] = []
        self.documents: list[tuple[str, str, bytes, str]] = []
        self.reused: list[str] = []  # chats that got the PDF by file id (no upload)
        self.polls: list[tuple[str, dict]] = []
        self.calls = 0
        self.fail_on = fail_on or set()
        self.permanent = permanent
        self.gone = {str(g) for g in gone}

    def get_updates(self, offset):
        return [u for u in self.updates if offset is None or u["update_id"] >= offset]

    def get_me(self):
        return {"username": "test_bcs_bot"}

    def send_message(self, chat_id, text: str) -> SendResult:
        chat_id = str(chat_id)
        if text in REPLY_TEXTS:
            self.replies.append((chat_id, text))
            return SendResult(message_id=1)
        self.calls += 1
        if chat_id in self.gone:
            raise TelegramError("Forbidden: bot was blocked by the user", permanent=True, recipient_gone=True)
        if self.calls in self.fail_on:
            raise TelegramError("simulated failure", permanent=self.permanent)
        self.sent.append(text)
        self.sent_to.append((chat_id, text))
        return SendResult(message_id=1000 + len(self.sent))

    def send_poll(self, chat_id, poll: dict) -> SendResult:
        """Counted as an edition message (call number) like send_message."""
        chat_id = str(chat_id)
        self.calls += 1
        if chat_id in self.gone:
            raise TelegramError("Forbidden: bot was blocked by the user", permanent=True, recipient_gone=True)
        if self.calls in self.fail_on:
            raise TelegramError("simulated failure", permanent=self.permanent)
        self.polls.append((chat_id, poll))
        return SendResult(message_id=7000 + len(self.polls), poll_id=f"poll-{len(self.polls)}")

    def send_document(self, chat_id, content: bytes, filename: str, caption: str = "", file_id: str | None = None) -> SendResult:
        """Counted as an edition message (call number) like send_message.
        Records ``file_id`` reuse in ``uploads``/``reused``."""
        chat_id = str(chat_id)
        self.calls += 1
        if chat_id in self.gone:
            raise TelegramError("Forbidden: bot was blocked by the user", permanent=True, recipient_gone=True)
        if self.calls in self.fail_on:
            raise TelegramError("simulated failure", permanent=self.permanent)
        self.documents.append((chat_id, filename, content, caption))
        if file_id:
            self.reused.append(chat_id)
        return SendResult(message_id=5000 + len(self.documents), file_id=file_id or "fake-file-id")


def no_sleep(_seconds):
    return None


@pytest.fixture
def make_pipeline(settings, sources):
    def factory(provider=None, telegram=None, dry_run=False, feed_dir: Path | None = None, store=None, pdf_builder=None):
        provider = provider or MockProvider()
        store = store or StateStore(settings.state_path, settings.state.retention_days, settings.state.max_run_history)
        return Pipeline(
            settings,
            sources,
            store,
            build_client(settings, provider, sleep=no_sleep),
            offline_article_fetcher(settings, SAMPLE_DIR / "articles"),
            telegram=telegram,
            dry_run=dry_run,
            offline_feed_dir=feed_dir or SAMPLE_DIR / "feeds",
            pdf_builder=pdf_builder,
        )

    return factory


def forget_sent(settings, key: str) -> None:
    """Make the sample feeds news again after edition ``key``: an edition needs a story to go out."""
    state = json.loads(settings.state_path.read_text(encoding="utf-8"))
    state.update(events={}, articles={})
    del state["editions"][key]
    state.get("digest", {}).pop(key, None)
    settings.state_path.write_text(json.dumps(state, ensure_ascii=False), encoding="utf-8")
