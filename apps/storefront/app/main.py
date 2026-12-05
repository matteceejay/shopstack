"""Storefront: the public entry point (backend-for-frontend).

Serves the web page and routes /api/* to the internal services. Only this
service is exposed to the internet; catalog, cart, checkout and payment stay private.
"""

import os
from pathlib import Path

import httpx
from fastapi import Request, Response
from fastapi.responses import FileResponse

from shopstack_common import create_app, get_logger

log = get_logger(__name__)

CATALOG_URL = os.getenv("CATALOG_URL", "http://localhost:8001")
CART_URL = os.getenv("CART_URL", "http://localhost:8002")
CHECKOUT_URL = os.getenv("CHECKOUT_URL", "http://localhost:8004")
STATIC_DIR = Path(__file__).parent / "static"

http = httpx.Client(timeout=httpx.Timeout(10.0, connect=2.0))
PASS_HEADERS = {"content-type", "cache-control"}

app = create_app(title="storefront", on_shutdown=http.close)


def _forward(method: str, url: str, request_body: bytes | None = None) -> Response:
    try:
        upstream = http.request(
            method, url, content=request_body, headers={"content-type": "application/json"}
        )
    except httpx.HTTPError as exc:
        log.error("upstream unreachable", extra={"url": url, "error": str(exc)})
        return Response('{"detail":"upstream unavailable"}', status_code=503, media_type="application/json")
    headers = {k: v for k, v in upstream.headers.items() if k.lower() in PASS_HEADERS}
    return Response(content=upstream.content, status_code=upstream.status_code, headers=headers)


@app.get("/", include_in_schema=False)
def index():
    return FileResponse(STATIC_DIR / "index.html")


@app.get("/api/products")
def products(request: Request):
    query = request.url.query
    return _forward("GET", f"{CATALOG_URL}/products" + (f"?{query}" if query else ""))


@app.get("/api/products/{sku}")
def product(sku: str):
    return _forward("GET", f"{CATALOG_URL}/products/{sku}")


@app.post("/api/cart")
def create_cart():
    return _forward("POST", f"{CART_URL}/carts")


@app.get("/api/cart/{cart_id}")
def get_cart(cart_id: str):
    return _forward("GET", f"{CART_URL}/carts/{cart_id}")


@app.post("/api/cart/{cart_id}/items")
async def add_item(cart_id: str, request: Request):
    return _forward("POST", f"{CART_URL}/carts/{cart_id}/items", await request.body())


@app.delete("/api/cart/{cart_id}/items/{sku}")
def remove_item(cart_id: str, sku: str):
    return _forward("DELETE", f"{CART_URL}/carts/{cart_id}/items/{sku}")


@app.post("/api/checkout")
async def checkout(request: Request):
    return _forward("POST", f"{CHECKOUT_URL}/checkout", await request.body())


@app.get("/api/orders/{order_id}")
def order(order_id: str):
    return _forward("GET", f"{CHECKOUT_URL}/orders/{order_id}")
