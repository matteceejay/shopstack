"""Catalog service: product listing. Read-heavy and cacheable at the edge (CloudFront)."""

from fastapi import HTTPException, Response

from shopstack_common import create_app, get_logger

log = get_logger(__name__)

PRODUCTS = [
    {"sku": "SKU-1001", "name": "Trail Running Shoes", "category": "footwear", "price_cents": 12900},
    {"sku": "SKU-1002", "name": "Waterproof Hiking Boots", "category": "footwear", "price_cents": 18900},
    {"sku": "SKU-2001", "name": "Merino Base Layer", "category": "apparel", "price_cents": 7900},
    {"sku": "SKU-2002", "name": "Packable Rain Jacket", "category": "apparel", "price_cents": 14900},
    {"sku": "SKU-3001", "name": "30L Daypack", "category": "gear", "price_cents": 9900},
    {"sku": "SKU-3002", "name": "Insulated Water Bottle", "category": "gear", "price_cents": 3400},
    {"sku": "SKU-3003", "name": "Headlamp 400 Lumen", "category": "gear", "price_cents": 4500},
    {"sku": "SKU-4001", "name": "Ultralight Tent 2P", "category": "camping", "price_cents": 34900},
]
PRODUCTS_BY_SKU = {p["sku"]: p for p in PRODUCTS}

# Browsers cache 60s, CloudFront (shared cache) 300s. Product reads never hit
# the cluster during a flash sale once the edge cache is warm.
CACHE_HEADER = "public, max-age=60, s-maxage=300"

app = create_app(title="catalog")


@app.get("/products")
def list_products(response: Response, category: str | None = None):
    response.headers["Cache-Control"] = CACHE_HEADER
    items = [p for p in PRODUCTS if category is None or p["category"] == category]
    return {"items": items, "count": len(items)}


@app.get("/products/{sku}")
def get_product(sku: str, response: Response):
    product = PRODUCTS_BY_SKU.get(sku)
    if product is None:
        raise HTTPException(status_code=404, detail=f"product {sku} not found")
    response.headers["Cache-Control"] = CACHE_HEADER
    return product
