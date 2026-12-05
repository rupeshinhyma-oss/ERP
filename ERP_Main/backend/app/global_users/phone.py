"""Shared phone normalization, validation, and unambiguous identifier lookup helpers."""

from __future__ import annotations

import re
from typing import Callable, Iterable, TypeVar

_ALLOWED_PHONE_RE = re.compile(r"^\+?[\d\s\-().]+$")
_NON_DIGIT_RE = re.compile(r"\D")

T = TypeVar("T")


def normalize_phone(value: str | None) -> str | None:
    """Trim outer whitespace and collapse internal whitespace runs; return None if blank."""
    if value is None:
        return None
    cleaned = " ".join(value.strip().split())
    return cleaned or None


def phone_digits(value: str | None) -> str:
    """Return only ASCII digits from a phone string."""
    return _NON_DIGIT_RE.sub("", value or "")


def validate_phone(value: str | None) -> str:
    """Validate and normalize a compulsory phone number (6..30 chars, >= 6 digits)."""
    cleaned = normalize_phone(value)
    if not cleaned:
        raise ValueError("Phone number is required.")
    if len(cleaned) < 6 or len(cleaned) > 30:
        raise ValueError("Phone number must be between 6 and 30 characters.")
    if not _ALLOWED_PHONE_RE.match(cleaned) or len(phone_digits(cleaned)) < 6:
        raise ValueError("Enter a valid phone number with at least 6 digits.")
    return cleaned


def looks_like_phone(identifier: str | None) -> bool:
    """Return True when an identifier is shaped like a phone number (no '@', >= 6 digits)."""
    cleaned = normalize_phone(identifier)
    if not cleaned or "@" in cleaned:
        return False
    return bool(_ALLOWED_PHONE_RE.match(cleaned)) and len(phone_digits(cleaned)) >= 6


def phones_equal(stored: str | None, candidate: str | None) -> bool:
    """Return True when two phone numbers represent the same number."""
    norm_a = normalize_phone(stored)
    norm_b = normalize_phone(candidate)
    if not norm_a or not norm_b:
        return False
    if norm_a == norm_b:
        return True
    digits_a = phone_digits(norm_a)
    digits_b = phone_digits(norm_b)
    return bool(digits_a and digits_a == digits_b)


def pick_unique_phone_match(
    candidates: Iterable[T],
    identifier: str,
    get_phone: Callable[[T], str | None],
) -> T | None:
    """
    Pick the single unambiguous record matching ``identifier`` by phone number.

    Prefers exact normalized string match, then exact digits match, and finally an
    unambiguous >= 10-digit suffix match (for local 10-digit input against ``+91 ...``
    stored values) only if exactly one candidate matches.
    """
    clean_id = normalize_phone(identifier)
    if not clean_id:
        return None
    rows = list(candidates)

    exact = [r for r in rows if normalize_phone(get_phone(r)) == clean_id]
    if len(exact) == 1:
        return exact[0]
    if len(exact) > 1:
        return None

    target_digits = phone_digits(clean_id)
    if len(target_digits) < 6:
        return None

    digit_exact = [r for r in rows if phone_digits(get_phone(r)) == target_digits]
    if len(digit_exact) == 1:
        return digit_exact[0]
    if len(digit_exact) > 1:
        return None

    if len(target_digits) >= 10:
        suffix = [
            r
            for r in rows
            if (d := phone_digits(get_phone(r))) and (d.endswith(target_digits) or target_digits.endswith(d))
        ]
        if len(suffix) == 1:
            return suffix[0]
    return None
