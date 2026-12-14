"""Promo discount maths and the "flag service is down" fallback.

No flagd, Postgres or network needed: without FLAGD_OFREP_URL the OpenFeature
client has no provider and must return the coded default (no discount).
"""

from app.main import MAX_PROMO_PERCENT, _promo_percent, promo_discount_cents


def test_ten_percent_off():
    assert promo_discount_cents(29200, 10) == 2920


def test_rounds_down_never_overcharges_the_discount():
    assert promo_discount_cents(999, 10) == 99


def test_guardrail_caps_a_bad_flag_value():
    assert promo_discount_cents(10000, 100) == 10000 * MAX_PROMO_PERCENT // 100
    assert promo_discount_cents(10000, -5) == 0


def test_no_flag_service_means_no_discount():
    assert _promo_percent("0" * 32) == 0
