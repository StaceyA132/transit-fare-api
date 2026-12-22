"""Small input checks done in Python before calling the database.

The PL/SQL package re-checks everything, so these exist to give clear 400 errors
for malformed requests (missing fields, wrong types) without a database round trip.
"""
from __future__ import annotations

import re
from datetime import date
from typing import Any

from .errors import ApiError

PAYMENT_METHODS = {"CASH", "CREDIT", "DEBIT", "FARE_CARD"}
CARD_NUMBER = re.compile(r"^\d{16}$")
CODE = re.compile(r"^[A-Z0-9_\-]{1,30}$")


def require_json(body: Any) -> dict:
    if not isinstance(body, dict):
        raise ApiError("Request body must be a JSON object")
    return body


def code(value: Any, field: str, required: bool = True) -> str | None:
    if value is None or value == "":
        if required:
            raise ApiError(f"{field} is required")
        return None
    if not isinstance(value, str) or not CODE.match(value.upper()):
        raise ApiError(f"{field} must be a short code such as SINGLE_RIDE")
    return value.upper()


def quantity(value: Any) -> int:
    if isinstance(value, bool):
        raise ApiError("quantity must be a whole number")
    if isinstance(value, int):
        return value
    if isinstance(value, str) and re.fullmatch(r"-?\d+", value.strip()):
        return int(value)
    raise ApiError("quantity must be a whole number")


def amount(value: Any) -> float:
    if isinstance(value, bool):
        raise ApiError("amount must be a number")
    try:
        return round(float(value), 2)
    except (TypeError, ValueError):
        raise ApiError("amount must be a number") from None


def payment_method(value: Any) -> str:
    method = code(value, "payment_method")
    if method not in PAYMENT_METHODS:
        raise ApiError("payment_method must be one of " + ", ".join(sorted(PAYMENT_METHODS)))
    return method


def card_number(value: Any, required: bool = True) -> str | None:
    if value is None or value == "":
        if required:
            raise ApiError("card_number is required")
        return None
    text = str(value).replace(" ", "")
    if not CARD_NUMBER.match(text):
        raise ApiError("card_number must be 16 digits")
    return text


def iso_date(value: str | None) -> date:
    if not value:
        return date.today()
    try:
        return date.fromisoformat(value)
    except ValueError:
        raise ApiError("date must look like 2026-12-22") from None


def limit(value: str | None, default: int = 20, maximum: int = 100) -> int:
    if value is None:
        return default
    try:
        number = int(value)
    except ValueError:
        raise ApiError("limit must be a whole number") from None
    return max(1, min(number, maximum))
