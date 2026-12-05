from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_list_products_is_cacheable():
    r = client.get("/products")
    assert r.status_code == 200
    assert r.json()["count"] >= 1
    assert "s-maxage" in r.headers["cache-control"]


def test_filter_by_category():
    r = client.get("/products", params={"category": "footwear"})
    assert all(p["category"] == "footwear" for p in r.json()["items"])


def test_unknown_sku_returns_404():
    assert client.get("/products/NOPE").status_code == 404


def test_health_and_metrics():
    assert client.get("/healthz").status_code == 200
    assert client.get("/readyz").status_code == 200
    assert "http_requests_total" in client.get("/metrics").text
