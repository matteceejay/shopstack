"""Cart service: shopping carts in Redis (fast, expiring, horizontally scalable)."""

import os
import re
import uuid

import redis
from fastapi import HTTPException
from pydantic import BaseModel, Field

from shopstack_common import create_app, get_logger

log = get_logger(__name__)

REDIS_URL = os.getenv("REDIS_URL", "redis://localhost:6379/0")
CART_TTL_SECONDS = int(os.getenv("CART_TTL_SECONDS", str(7 * 24 * 3600)))
CART_ID_PATTERN = re.compile(r"^[0-9a-f]{32}$")

r = redis.Redis.from_url(REDIS_URL, decode_responses=True, socket_timeout=2, socket_connect_timeout=2)


def _key(cart_id: str) -> str:
    if not CART_ID_PATTERN.match(cart_id):
        raise HTTPException(status_code=400, detail="invalid cart id")
    return f"cart:{cart_id}"


def _ready() -> None:
    r.ping()


app = create_app(title="cart", readiness_check=_ready)


class AddItem(BaseModel):
    sku: str = Field(pattern=r"^SKU-\d{4}$")
    quantity: int = Field(default=1, ge=1, le=20)


@app.post("/carts", status_code=201)
def create_cart():
    cart_id = uuid.uuid4().hex
    log.info("cart created", extra={"cart_id": cart_id})
    return {"cart_id": cart_id, "items": {}}


@app.get("/carts/{cart_id}")
def get_cart(cart_id: str):
    items = {sku: int(qty) for sku, qty in r.hgetall(_key(cart_id)).items()}
    return {"cart_id": cart_id, "items": items}


@app.post("/carts/{cart_id}/items")
def add_item(cart_id: str, item: AddItem):
    key = _key(cart_id)
    pipe = r.pipeline()
    pipe.hincrby(key, item.sku, item.quantity)
    pipe.expire(key, CART_TTL_SECONDS)
    pipe.execute()
    return get_cart(cart_id)


@app.delete("/carts/{cart_id}/items/{sku}")
def remove_item(cart_id: str, sku: str):
    r.hdel(_key(cart_id), sku)
    return get_cart(cart_id)


@app.delete("/carts/{cart_id}", status_code=204)
def clear_cart(cart_id: str):
    r.delete(_key(cart_id))
