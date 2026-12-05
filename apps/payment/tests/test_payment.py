import uuid

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def _charge(token: str, order_id: str | None = None):
    return client.post(
        "/charges",
        json={"order_id": order_id or uuid.uuid4().hex, "amount_cents": 5000, "payment_token": token},
    )


def test_successful_charge():
    r = _charge("tok_visa")
    assert r.status_code == 201
    assert r.json()["status"] == "succeeded"


def test_declined_card():
    assert _charge("tok_decline").status_code == 402


def test_raw_card_number_is_rejected():
    r = _charge("4111 1111 1111 1111")
    assert r.status_code == 400
    assert "raw card numbers" in r.json()["detail"]


def test_idempotent_retry_returns_same_charge():
    order_id = uuid.uuid4().hex
    first = _charge("tok_visa", order_id).json()
    second = _charge("tok_visa", order_id).json()
    assert first["charge_id"] == second["charge_id"]
