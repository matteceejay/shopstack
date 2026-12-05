"""Validation tests that run without Postgres, Redis or SQS (TestClient without lifespan)."""

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)  # no "with" block, so startup (DB connect) does not run


def test_rejects_bad_cart_id():
    r = client.post("/checkout", json={"cart_id": "bad", "email": "a@b.co", "payment_token": "tok_visa"})
    assert r.status_code == 422


def test_rejects_bad_email():
    r = client.post(
        "/checkout",
        json={"cart_id": "0" * 32, "email": "not-an-email", "payment_token": "tok_visa"},
    )
    assert r.status_code == 422
