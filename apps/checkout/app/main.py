"""Checkout service: the money path.

Flow: read cart -> price items from catalog -> save order -> charge payment ->
mark PAID -> publish to SQS for async fulfillment -> clear cart.

Its metrics drive the most important SLO in the platform: checkout success rate.
"""

import json
import os
import time
import uuid
from functools import lru_cache

import boto3
import httpx
from fastapi import HTTPException
from openfeature import api as openfeature
from openfeature.contrib.provider.ofrep import OFREPProvider
from openfeature.evaluation_context import EvaluationContext
from opentelemetry import propagate
from prometheus_client import Counter
from psycopg.types.json import Jsonb
from psycopg_pool import ConnectionPool
from pydantic import BaseModel, Field

from shopstack_common import create_app, get_logger

log = get_logger(__name__)

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://shop:shop@localhost:5432/shop")
CART_URL = os.getenv("CART_URL", "http://localhost:8002")
CATALOG_URL = os.getenv("CATALOG_URL", "http://localhost:8001")
PAYMENT_URL = os.getenv("PAYMENT_URL", "http://localhost:8003")
ORDERS_QUEUE_URL = os.getenv("ORDERS_QUEUE_URL", "")
ORDERS_QUEUE_NAME = os.getenv("ORDERS_QUEUE_NAME", "orders")
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
# Feature flags (OpenFeature). Empty = no flag service: every flag returns its
# coded default, so local runs, tests and a flagd outage all behave the same.
FLAGD_OFREP_URL = os.getenv("FLAGD_OFREP_URL", "")
MAX_PROMO_PERCENT = 50  # guardrail: a bad flag value can never give goods away

CHECKOUTS = Counter("shopstack_checkout_total", "Checkout attempts by outcome", ["outcome"])
ORDER_VALUE = Counter("shopstack_order_value_cents_total", "Revenue from paid orders, in cents")
ENQUEUE_FAILURES = Counter("shopstack_checkout_enqueue_failures_total", "Paid orders that failed to publish")
PROMO_ORDERS = Counter("shopstack_checkout_promo_total", "Checkouts by promo discount applied", ["percent"])

if FLAGD_OFREP_URL:
    # Short timeout: checkout must never wait on the flag service. On any error
    # the SDK returns the default (no discount) and the order goes through.
    openfeature.set_provider(OFREPProvider(base_url=FLAGD_OFREP_URL, timeout=0.3))
flags = openfeature.get_client("checkout")

pool = ConnectionPool(DATABASE_URL, min_size=1, max_size=10, open=False, kwargs={"autocommit": True})
http = httpx.Client(timeout=httpx.Timeout(5.0, connect=2.0))
sqs = boto3.client("sqs", region_name=AWS_REGION)

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS orders (
    id          TEXT PRIMARY KEY,
    email       TEXT NOT NULL,
    items       JSONB NOT NULL,
    total_cents INTEGER NOT NULL,
    status      TEXT NOT NULL,
    charge_id   TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS orders_status_idx ON orders (status);
"""


def _startup() -> None:
    pool.open(wait=True, timeout=60)
    # Advisory lock: several replicas can start at once without racing on DDL
    for attempt in range(30):
        try:
            with pool.connection() as conn, conn.transaction():
                conn.execute("SELECT pg_advisory_xact_lock(4242)")
                conn.execute(SCHEMA_SQL)
            log.info("schema ready")
            return
        except Exception as exc:  # noqa: BLE001
            log.warning("waiting for database", extra={"attempt": attempt, "error": str(exc)})
            time.sleep(2)
    raise RuntimeError("database not available")


def _shutdown() -> None:
    pool.close()
    http.close()


def _ready() -> None:
    with pool.connection() as conn:
        conn.execute("SELECT 1")


app = create_app(title="checkout", readiness_check=_ready, on_startup=_startup, on_shutdown=_shutdown)


@lru_cache(maxsize=1)
def _queue_url() -> str:
    return ORDERS_QUEUE_URL or sqs.get_queue_url(QueueName=ORDERS_QUEUE_NAME)["QueueUrl"]


def _set_status(order_id: str, status: str, charge_id: str | None = None) -> None:
    with pool.connection() as conn:
        conn.execute(
            "UPDATE orders SET status = %s, charge_id = COALESCE(%s, charge_id), updated_at = now() WHERE id = %s",
            (status, charge_id, order_id),
        )


def promo_discount_cents(total_cents: int, percent: int) -> int:
    """Discount for a promo percentage, clamped to 0..MAX_PROMO_PERCENT, rounded down."""
    return total_cents * clamp_promo(percent) // 100


def clamp_promo(percent: int) -> int:
    return max(0, min(int(percent), MAX_PROMO_PERCENT))


def _promo_percent(cart_id: str) -> int:
    # The cart is the targeting key: the same cart always gets the same answer,
    # so a 10% rollout means 10% of carts, consistently, not 10% of requests.
    return flags.get_integer_value("checkout-promo-discount", 0, EvaluationContext(targeting_key=cart_id))


def _publish_order(order_id: str) -> None:
    # Carry the trace context through the queue so one trace covers
    # browser -> storefront -> checkout -> SQS -> order-worker.
    carrier: dict[str, str] = {}
    propagate.inject(carrier)
    attributes = {k: {"DataType": "String", "StringValue": v} for k, v in carrier.items()}
    sqs.send_message(
        QueueUrl=_queue_url(),
        MessageBody=json.dumps({"order_id": order_id}),
        MessageAttributes=attributes,
    )


class CheckoutRequest(BaseModel):
    cart_id: str = Field(pattern=r"^[0-9a-f]{32}$")
    email: str = Field(pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$", max_length=254)
    payment_token: str = Field(min_length=1, max_length=100)


@app.post("/checkout", status_code=201)
def checkout(req: CheckoutRequest):
    # 1. Read the cart
    cart = http.get(f"{CART_URL}/carts/{req.cart_id}")
    cart.raise_for_status()
    items = cart.json()["items"]
    if not items:
        CHECKOUTS.labels(outcome="invalid_cart").inc()
        raise HTTPException(status_code=400, detail="cart is empty")

    # 2. Price every line from the catalog (never trust prices sent by the client)
    lines, total = [], 0
    for sku, qty in items.items():
        p = http.get(f"{CATALOG_URL}/products/{sku}")
        if p.status_code == 404:
            CHECKOUTS.labels(outcome="invalid_cart").inc()
            raise HTTPException(status_code=400, detail=f"unknown product {sku}")
        p.raise_for_status()
        product = p.json()
        line_total = product["price_cents"] * qty
        lines.append({"sku": sku, "quantity": qty, "unit_cents": product["price_cents"], "line_cents": line_total})
        total += line_total

    # 2b. Promo discount, controlled by the "checkout-promo-discount" feature flag
    promo_percent = _promo_percent(req.cart_id)
    discount = promo_discount_cents(total, promo_percent)
    total -= discount
    PROMO_ORDERS.labels(percent=str(clamp_promo(promo_percent) if discount else 0)).inc()

    # 3. Save the order before charging, so every charge maps to an order
    order_id = uuid.uuid4().hex
    with pool.connection() as conn:
        conn.execute(
            "INSERT INTO orders (id, email, items, total_cents, status) VALUES (%s, %s, %s, %s, 'PENDING_PAYMENT')",
            (order_id, req.email, Jsonb(lines), total),
        )

    # 4. Charge. order_id doubles as the idempotency key.
    try:
        pay = http.post(
            f"{PAYMENT_URL}/charges",
            json={"order_id": order_id, "amount_cents": total, "payment_token": req.payment_token},
        )
    except httpx.HTTPError as exc:
        _set_status(order_id, "PAYMENT_ERROR")
        CHECKOUTS.labels(outcome="payment_error").inc()
        log.error("payment service unreachable", extra={"order_id": order_id, "error": str(exc)})
        raise HTTPException(status_code=502, detail="payment service unavailable") from exc

    if pay.status_code == 402:
        _set_status(order_id, "PAYMENT_DECLINED")
        CHECKOUTS.labels(outcome="declined").inc()
        raise HTTPException(status_code=402, detail="payment declined")
    if pay.status_code == 400:
        _set_status(order_id, "PAYMENT_REJECTED")
        CHECKOUTS.labels(outcome="invalid_payment").inc()
        raise HTTPException(status_code=400, detail=pay.json().get("detail", "invalid payment"))
    if pay.status_code >= 300:
        _set_status(order_id, "PAYMENT_ERROR")
        CHECKOUTS.labels(outcome="payment_error").inc()
        raise HTTPException(status_code=502, detail="payment failed")

    charge_id = pay.json()["charge_id"]
    _set_status(order_id, "PAID", charge_id)

    # 5. Hand off fulfillment. The customer is already charged, so a queue
    #    failure is alerted on, not returned as an error.
    try:
        _publish_order(order_id)
    except Exception as exc:  # noqa: BLE001
        ENQUEUE_FAILURES.inc()
        log.error("failed to publish order", extra={"order_id": order_id, "error": str(exc)})

    # 6. Clear the cart (best effort)
    try:
        http.delete(f"{CART_URL}/carts/{req.cart_id}")
    except httpx.HTTPError:
        log.warning("failed to clear cart", extra={"cart_id": req.cart_id})

    CHECKOUTS.labels(outcome="success").inc()
    ORDER_VALUE.inc(total)
    log.info("order placed", extra={"order_id": order_id, "total_cents": total, "lines": len(lines)})
    return {
        "order_id": order_id,
        "status": "PAID",
        "total_cents": total,
        "discount_cents": discount,
        "items": lines,
    }


@app.get("/orders/{order_id}")
def get_order(order_id: str):
    with pool.connection() as conn:
        row = conn.execute(
            "SELECT id, status, total_cents, items, created_at, updated_at FROM orders WHERE id = %s",
            (order_id,),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="order not found")
    return {
        "order_id": row[0],
        "status": row[1],
        "total_cents": row[2],
        "items": row[3],
        "created_at": row[4].isoformat(),
        "updated_at": row[5].isoformat(),
    }
