#!/usr/bin/env bash
# End-to-end test of the purchase journey through the storefront.
# Usage: ./scripts/smoke-test.sh [base_url]    (default http://localhost:8080)
set -euo pipefail

BASE="${1:-http://localhost:8080}"
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; exit 1; }

echo "Testing $BASE"

# 0. Wait up to 60s for the storefront to be ready (containers may still be starting)
for i in $(seq 1 30); do
  if curl -sf "$BASE/readyz" >/dev/null 2>&1; then break; fi
  [ "$i" -eq 30 ] && fail "storefront not reachable at $BASE (check: docker compose ps / docker compose logs storefront)"
  sleep 2
done
pass "storefront is up"

# 1. Catalog is served and cacheable at the edge
headers=$(curl -s -D - -o /dev/null "$BASE/api/products" || true)
echo "$headers" | grep -qi "cache-control: .*s-maxage" && pass "catalog is CDN-cacheable" || fail "catalog cache header"

count=$(curl -sf "$BASE/api/products" | jq '.count') || fail "catalog request failed"
[ "$count" -ge 1 ] && pass "catalog returned $count products" || fail "catalog empty"

# 2. Cart
cart=$(curl -sf -X POST "$BASE/api/cart" | jq -r '.cart_id') || fail "could not create cart"
curl -sf -X POST "$BASE/api/cart/$cart/items" -H 'content-type: application/json' -d '{"sku":"SKU-1001","quantity":2}' >/dev/null || fail "add item 1"
curl -sf -X POST "$BASE/api/cart/$cart/items" -H 'content-type: application/json' -d '{"sku":"SKU-3002","quantity":1}' >/dev/null || fail "add item 2"
items=$(curl -sf "$BASE/api/cart/$cart" | jq '.items | length') || fail "read cart"
[ "$items" -eq 2 ] && pass "cart holds 2 line items" || fail "cart contents"

# 3. Successful checkout -> PAID
order=$(curl -sf -X POST "$BASE/api/checkout" -H 'content-type: application/json' \
  -d "{\"cart_id\":\"$cart\",\"email\":\"shopper@example.com\",\"payment_token\":\"tok_visa\"}") \
  || fail "checkout request failed (check: docker compose logs checkout)"
order_id=$(echo "$order" | jq -r '.order_id')
total=$(echo "$order" | jq -r '.total_cents')
[ "$total" -eq 29200 ] && pass "order $order_id paid, total \$$((total / 100)).$(printf %02d $((total % 100)))" || fail "order total was $total"

# 4. Async fulfillment through SQS -> FULFILLED
status=""
for _ in $(seq 1 20); do
  status=$(curl -sf "$BASE/api/orders/$order_id" | jq -r '.status' || echo "unknown")
  [ "$status" = "FULFILLED" ] && break
  sleep 1
done
[ "$status" = "FULFILLED" ] && pass "order fulfilled by worker via queue" || fail "order stuck in $status (check: docker compose logs order-worker)"

# 5. Declined card -> 402, order not charged
cart2=$(curl -sf -X POST "$BASE/api/cart" | jq -r '.cart_id') || fail "could not create second cart"
curl -sf -X POST "$BASE/api/cart/$cart2/items" -H 'content-type: application/json' -d '{"sku":"SKU-2001","quantity":1}' >/dev/null || fail "add item to second cart"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/checkout" -H 'content-type: application/json' \
  -d "{\"cart_id\":\"$cart2\",\"email\":\"shopper@example.com\",\"payment_token\":\"tok_decline\"}")
[ "$code" = "402" ] && pass "declined card returns 402" || fail "declined card returned $code"

# 6. PCI guardrail: raw card numbers are refused
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/checkout" -H 'content-type: application/json' \
  -d "{\"cart_id\":\"$cart2\",\"email\":\"shopper@example.com\",\"payment_token\":\"4111111111111111\"}")
[ "$code" = "400" ] && pass "raw card number rejected (tokens only)" || fail "raw card number returned $code"

echo "All smoke tests passed"
