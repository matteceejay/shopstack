"""Payment service (mock gateway). This is the PCI "cardholder data environment" service.

Rules it enforces, like a real tokenized payment flow:
- Only payment TOKENS are accepted (tok_...). Raw card numbers are rejected.
- Tokens are never logged in full.
- order_id is the idempotency key: retrying a charge never charges twice.
"""

import re
import uuid

from fastapi import HTTPException
from prometheus_client import Counter
from pydantic import BaseModel, Field

from shopstack_common import create_app, get_logger

log = get_logger(__name__)

PAYMENTS = Counter("shopstack_payments_total", "Payment attempts by outcome", ["outcome"])

TOKEN_PATTERN = re.compile(r"^tok_[A-Za-z0-9_]{4,64}$")
PAN_PATTERN = re.compile(r"\d{13,19}")

# In-memory idempotency store. Fine for a mock; a real gateway keeps this server-side.
_charges: dict[str, dict] = {}

app = create_app(title="payment")


class ChargeRequest(BaseModel):
    order_id: str = Field(min_length=8, max_length=64)
    amount_cents: int = Field(gt=0, le=10_000_000)
    currency: str = Field(default="USD", pattern=r"^[A-Z]{3}$")
    payment_token: str = Field(min_length=1, max_length=100)


def _mask(token: str) -> str:
    return token[:4] + "****" + token[-4:] if len(token) > 8 else "****"


@app.post("/charges", status_code=201)
def create_charge(req: ChargeRequest):
    digits_only = req.payment_token.replace(" ", "").replace("-", "")
    if PAN_PATTERN.search(digits_only):
        PAYMENTS.labels(outcome="rejected_pan").inc()
        log.warning("raw card number rejected", extra={"order_id": req.order_id})
        raise HTTPException(status_code=400, detail="raw card numbers are not accepted; send a payment token")

    if not TOKEN_PATTERN.match(req.payment_token):
        PAYMENTS.labels(outcome="invalid_token").inc()
        raise HTTPException(status_code=400, detail="invalid payment token")

    if req.order_id in _charges:
        log.info("idempotent replay", extra={"order_id": req.order_id})
        return _charges[req.order_id]

    if req.payment_token == "tok_decline":
        PAYMENTS.labels(outcome="declined").inc()
        log.info("charge declined", extra={"order_id": req.order_id, "token": _mask(req.payment_token)})
        raise HTTPException(status_code=402, detail="card declined")

    charge = {
        "charge_id": f"ch_{uuid.uuid4().hex[:24]}",
        "order_id": req.order_id,
        "amount_cents": req.amount_cents,
        "currency": req.currency,
        "status": "succeeded",
    }
    _charges[req.order_id] = charge
    PAYMENTS.labels(outcome="succeeded").inc()
    log.info(
        "charge succeeded",
        extra={"order_id": req.order_id, "amount_cents": req.amount_cents, "token": _mask(req.payment_token)},
    )
    return charge
