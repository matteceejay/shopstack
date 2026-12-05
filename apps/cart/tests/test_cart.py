import fakeredis
from fastapi.testclient import TestClient

import app.main as cart

cart.r = fakeredis.FakeRedis(decode_responses=True)
client = TestClient(cart.app)


def test_cart_lifecycle():
    cart_id = client.post("/carts").json()["cart_id"]
    client.post(f"/carts/{cart_id}/items", json={"sku": "SKU-1001", "quantity": 2})
    body = client.post(f"/carts/{cart_id}/items", json={"sku": "SKU-1001", "quantity": 1}).json()
    assert body["items"] == {"SKU-1001": 3}

    client.delete(f"/carts/{cart_id}")
    assert client.get(f"/carts/{cart_id}").json()["items"] == {}


def test_rejects_bad_input():
    assert client.get("/carts/not-a-real-id").status_code == 400
    cart_id = client.post("/carts").json()["cart_id"]
    assert client.post(f"/carts/{cart_id}/items", json={"sku": "SKU-1001", "quantity": 99}).status_code == 422
