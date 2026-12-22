"""Provider-neutral LLM interface, error taxonomy and retry/budget control.

Adding a provider (e.g. a local model) means implementing
:class:`LLMProvider.generate_raw` and mapping its failures onto the error
classes below. Retries, spacing and the per-run call budget live in
:class:`LLMClient` and are shared by every provider. :class:`FallbackClient`
chains several providers (e.g. OpenAI first, Gemini as fallback).
"""

from __future__ import annotations

import json
import logging
import random
import re
import time
from abc import ABC, abstractmethod
from dataclasses import dataclass, field

log = logging.getLogger(__name__)


class LLMError(Exception):
    """Base class. Messages must never contain credentials."""


class QuotaExhaustedError(LLMError):
    """Daily/free-tier quota is used up. Stop calling the model this run."""


class BudgetExceededError(QuotaExhaustedError):
    """Our own per-run call budget is used up (protects the free quota)."""


class RateLimitError(LLMError):
    """Short-term rate limit (per minute). Retry after ``retry_after`` seconds."""

    def __init__(self, message: str, retry_after: float | None = None):
        super().__init__(message)
        self.retry_after = retry_after


class TransientLLMError(LLMError):
    """Network failure or 5xx. Worth a bounded retry."""


class PermanentLLMError(LLMError):
    """Bad credentials, bad request, etc. Never retried."""


class ModelUnavailableError(PermanentLLMError):
    """The configured model id does not exist or is not available to this key."""


class CallsKeptError(LLMError):
    """A check call would have fallen back onto calls kept for later work
    (``LLMRequest.keep_calls``); the optional step it belongs to is skipped."""


class InvalidResponseError(LLMError):
    """The model replied, but not with usable JSON (blocked, truncated, malformed)."""


@dataclass
class LLMRequest:
    task: str  # "screening" | "analysis" | "mcq" | "ping"
    system: str
    prompt: str
    # Structured copy of the input, used only by offline/mock providers.
    payload: dict = field(default_factory=dict)
    max_output_tokens: int | None = None
    # Provider tried first by FallbackClient (a second model for check calls);
    # a name that is not configured or is disabled keeps the normal order.
    prefer_provider: str = ""
    # When that provider fails and the call falls back to another, it must
    # leave this many of that provider's calls for later work (the budget
    # gates counted the check as free for it); otherwise CallsKeptError.
    keep_calls: int = 0


class LLMProvider(ABC):
    name = "base"
    repeats_itself = False  # True: the same question always gets the same answer

    @abstractmethod
    def generate_raw(self, request: LLMRequest) -> str:
        """Return the model's raw text reply or raise an :class:`LLMError`."""

    def check_model(self) -> None:
        """Optional preflight check that does not consume generation quota."""

    @property
    def usage(self) -> dict:
        """Token usage reported by the API during this run."""
        if not hasattr(self, "_usage"):
            self._usage = {"requests": 0, "input_tokens": 0, "cached_input_tokens": 0, "output_tokens": 0}
        return self._usage

    def record_usage(self, input_tokens: int, output_tokens: int, cached_input_tokens: int = 0) -> None:
        self.usage["requests"] += 1
        self.usage["input_tokens"] += max(0, int(input_tokens or 0))
        self.usage["cached_input_tokens"] += max(0, int(cached_input_tokens or 0))
        self.usage["output_tokens"] += max(0, int(output_tokens or 0))


_FENCE = re.compile(r"^```(?:json)?\s*|\s*```$", re.I)


def parse_json_text(text: str) -> object:
    """Parse model output as JSON, tolerating code fences and surrounding prose."""
    if not isinstance(text, str) or not text.strip():
        raise InvalidResponseError("Empty model response")
    cleaned = _FENCE.sub("", text.strip())
    # ValueError: malformed JSON, or a number past int()'s 4300-digit limit;
    # RecursionError: nesting too deep. Either is an unusable reply.
    try:
        return json.loads(cleaned)
    except (ValueError, RecursionError):
        pass
    for open_ch, close_ch in (("{", "}"), ("[", "]")):
        start, end = cleaned.find(open_ch), cleaned.rfind(close_ch)
        if start != -1 and end > start:
            try:
                return json.loads(cleaned[start : end + 1])
            except (ValueError, RecursionError):
                continue
    raise InvalidResponseError("Model response is not valid JSON")


class LLMClient:
    """Wraps a provider with budget, spacing, bounded retries and backoff+jitter."""

    def __init__(
        self,
        provider: LLMProvider,
        max_calls: int,
        min_interval: float,
        max_retries: int,
        backoff_base: float,
        backoff_max: float,
        max_retry_after: float,
        sleep=time.sleep,
        clock=time.monotonic,
        rng: random.Random | None = None,
    ):
        self.provider = provider
        self.max_calls = max_calls
        self.min_interval = min_interval
        self.max_retries = max_retries
        self.backoff_base = backoff_base
        self.backoff_max = backoff_max
        self.max_retry_after = max_retry_after
        self._sleep = sleep
        self._clock = clock
        self._rng = rng or random.Random()
        self._last_call: float | None = None
        self.calls_made = 0
        self.quota_exhausted = False
        self.fallback_used = False
        self.last_provider = ""  # who answered the last successful request
        self.served: dict[str, int] = {}  # successful requests per task, for the run log

    @property
    def provider_names(self) -> list[str]:
        return [self.provider.name]

    def usage(self) -> dict:
        return {self.provider.name: {**self.provider.usage, "calls_incl_retries": self.calls_made, "tasks": dict(self.served)}}

    @property
    def remaining_calls(self) -> int:
        return max(0, self.max_calls - self.calls_made)

    @property
    def spare_calls(self) -> int:
        """Calls that could go into asking something a second time."""
        return 0 if self.provider.repeats_itself else self.remaining_calls

    def provider_for(self, prefer: str = "") -> str:
        """The provider a request would go to first (always this one)."""
        return self.provider.name

    def remaining_calls_for(self, name: str) -> int:
        return self.remaining_calls if name == self.provider.name else 0

    def _wait_for_spacing(self) -> None:
        if self._last_call is None:
            return
        elapsed = self._clock() - self._last_call
        if elapsed < self.min_interval:
            self._sleep(self.min_interval - elapsed)

    def _backoff(self, attempt: int) -> float:
        delay = min(self.backoff_max, self.backoff_base * (2**attempt))
        return delay * (0.5 + self._rng.random() / 2)  # "equal jitter"

    def generate_json(self, request: LLMRequest) -> object:
        if self.quota_exhausted:
            raise QuotaExhaustedError("Model quota already exhausted in this run")
        invalid_retries = 1
        attempt = 0
        while True:
            if self.calls_made >= self.max_calls:
                self.quota_exhausted = True
                raise BudgetExceededError(f"Per-run call budget of {self.max_calls} reached")
            self._wait_for_spacing()
            self.calls_made += 1
            self._last_call = self._clock()
            try:
                result = parse_json_text(self.provider.generate_raw(request))
                self.last_provider = self.provider.name
                self.served[request.task] = self.served.get(request.task, 0) + 1
                return result
            except QuotaExhaustedError:
                self.quota_exhausted = True
                raise
            except PermanentLLMError:
                raise
            except InvalidResponseError as exc:
                if invalid_retries <= 0:
                    raise
                invalid_retries -= 1
                log.warning("Invalid %s response (%s); retrying once", request.task, exc)
                continue
            except RateLimitError as exc:
                if attempt >= self.max_retries:
                    # Persistent rate limiting: stop using the model for this run.
                    self.quota_exhausted = True
                    raise QuotaExhaustedError(f"Rate limited after {attempt + 1} attempts") from exc
                wait = exc.retry_after if exc.retry_after is not None else self._backoff(attempt)
                if wait > self.max_retry_after:
                    self.quota_exhausted = True
                    raise QuotaExhaustedError(f"Server asked to wait {wait:.0f}s; treating as exhausted") from exc
                log.warning("Rate limited on %s; waiting %.1fs", request.task, wait)
                self._sleep(wait + self._rng.uniform(0, 1))
            except TransientLLMError as exc:
                if attempt >= self.max_retries:
                    raise
                wait = self._backoff(attempt)
                log.warning("Transient error on %s (%s); retrying in %.1fs", request.task, exc, wait)
                self._sleep(wait)
            attempt += 1


class FallbackClient:
    """Try providers in order (e.g. OpenAI, then Gemini).

    Each provider has its own :class:`LLMClient` (budget, spacing, retries).
    A provider that is out of quota/credit, rejects credentials or model, or
    keeps failing after its retries is disabled for the rest of the run and
    the next one takes over. Invalid output from one provider is retried on
    the next one for that request only. A request may name a provider to try
    first (``prefer_provider``, a second model for the optional check calls);
    the others follow in the usual order, so an unavailable preferred
    provider never fails the request. A preferred provider whose reply is
    unusable, or that keeps failing with temporary errors, is no longer tried
    first for the rest of the run, but stays enabled: it can still stand in
    when the main provider fails. Exposes the same interface the pipeline
    uses on :class:`LLMClient`.
    """

    def __init__(self, chain: list[LLMClient]):
        if not chain:
            raise PermanentLLMError("No usable LLM provider configured")
        self.chain = chain
        self.disabled: dict[str, str] = {}  # provider name -> reason
        self.demoted: dict[str, str] = {}  # no longer tried first for prefer_provider requests -> reason
        self.fallback_used = False
        self.last_provider = ""

    @property
    def calls_made(self) -> int:
        return sum(c.calls_made for c in self.chain)

    @property
    def quota_exhausted(self) -> bool:
        return all(c.provider.name in self.disabled for c in self.chain)

    @property
    def provider_names(self) -> list[str]:
        return [c.provider.name for c in self.chain]

    @property
    def remaining_calls(self) -> int:
        """Calls left on the provider that would serve the next request."""
        for c in self.chain:
            if c.provider.name not in self.disabled:
                return c.remaining_calls
        return 0

    @property
    def spare_calls(self) -> int:
        """Calls that could go into asking something a second time."""
        for c in self.chain:
            if c.provider.name not in self.disabled:
                return c.spare_calls
        return 0

    def provider_for(self, prefer: str = "") -> str:
        """The provider a request (preferring ``prefer``) would go to first;
        "" when every provider is disabled."""
        names = [c.provider.name for c in self.chain if c.provider.name not in self.disabled]
        if prefer in names and prefer not in self.demoted:
            return prefer
        return names[0] if names else ""

    def remaining_calls_for(self, name: str) -> int:
        """Calls left on one provider (0 if it is disabled or not configured)."""
        for c in self.chain:
            if c.provider.name == name and name not in self.disabled:
                return c.remaining_calls
        return 0

    def usage(self) -> dict:
        return {c.provider.name: {**c.provider.usage, "calls_incl_retries": c.calls_made, "tasks": dict(c.served)} for c in self.chain}

    def _disable(self, name: str, exc: Exception) -> None:
        self.disabled[name] = f"{type(exc).__name__}: {exc}"[:300]
        log.warning("Provider %s disabled for this run: %s", name, exc)

    def _demote(self, name: str, exc: Exception) -> None:
        self.demoted[name] = f"{type(exc).__name__}: {exc}"[:300]
        log.warning("Provider %s no longer tried first for check calls this run: %s", name, exc)

    def generate_json(self, request: LLMRequest) -> object:
        errors: list[Exception] = []
        prefer = self.provider_for(request.prefer_provider) if request.prefer_provider else ""
        prefer = prefer if prefer == request.prefer_provider else ""
        order = list(enumerate(self.chain))
        if prefer:  # stable sort: the preferred one first, the rest in order
            order.sort(key=lambda pair: pair[1].provider.name != prefer)
        for index, client in order:
            name = client.provider.name
            if name in self.disabled:
                continue
            if prefer and name != prefer and request.keep_calls and client.remaining_calls <= request.keep_calls:
                errors.append(CallsKeptError(
                    f"{request.task} not moved to {name}: its last {client.remaining_calls} call(s) are kept for later work"))
                continue
            try:
                result = client.generate_json(request)
            except (QuotaExhaustedError, PermanentLLMError) as exc:
                self._disable(name, exc)
                errors.append(exc)
                continue
            except TransientLLMError as exc:
                # On an optional check call the preferred provider only steps
                # aside: it may still be needed when the main provider fails.
                if name == prefer:
                    self._demote(name, exc)
                else:
                    self._disable(name, exc)
                errors.append(exc)
                continue
            except InvalidResponseError as exc:
                log.warning("Provider %s gave unusable output for %s; trying next provider", name, request.task)
                if name == prefer:
                    self._demote(name, exc)
                errors.append(exc)
                continue
            if index > 0 and name != request.prefer_provider:  # asked-for is not a fallback
                self.fallback_used = True
            self.last_provider = name
            return result
        if self.quota_exhausted and any(isinstance(e, QuotaExhaustedError) for e in errors):
            raise QuotaExhaustedError("All providers are out of quota/credit: " + "; ".join(self.disabled.values()))
        if errors:
            raise errors[-1]
        raise QuotaExhaustedError("All providers are disabled for this run: " + "; ".join(self.disabled.values()))


def calls_fit(client: object, own: int, checks: int = 0, prefer: str = "") -> bool:
    """Whether ``own`` calls on the main model and ``checks`` calls preferring
    ``prefer`` (a second model for check calls) fit what is left of the run's
    budget; check calls count against the main model when they would run on it."""
    pick = getattr(client, "provider_for", None)
    left = getattr(client, "remaining_calls_for", None)
    if pick is None or left is None:  # a client without per-provider budgets
        return getattr(client, "remaining_calls", own + checks) >= own + checks
    main, check = pick(""), pick(prefer) if prefer else pick("")
    if main == check:
        return left(main) >= own + checks
    return left(main) >= own and left(check) >= checks
