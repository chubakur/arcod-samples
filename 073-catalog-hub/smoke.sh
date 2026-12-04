#!/usr/bin/env bash
# 073-catalog-hub: Postgres catalog, Redis cache/queue/counters, S3 media and
# audit reports, Keycloak vendors, Mailpit letters, supplier ERP mock.
# Node API + Go media worker + Python price audit.
#
# The smoke creates a product with two variants in one transaction, proves a
# duplicate SKU rolls it back, publishes the product, waits for the Python
# margin audit, uploads a PNG that Go validates and hashes, uploads a non-image
# that Go rejects, reads the storefront from cache, counts views, syncs stock
# from the ERP, invalidates the cache and reads both letters. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT="${PORT:-8095}"
MEDIA_PORT="$((PORT + 1))"
AUDIT_PORT="$((PORT + 2))"
MOCK_PORT="${MOCK_PORT:-8094}"
BASE="http://localhost:$PORT"
MEDIA_BASE="http://localhost:$MEDIA_PORT"
AUDIT_BASE="http://localhost:$AUDIT_PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-073-body.json
MAIL=/tmp/arcod-073-mail.json
MOCK_JS=/tmp/arcod-073-mock-$$.cjs
MOCK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }
arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}
token() {
  docker compose -f "$COMPOSE" exec -T service node -e "
fetch('http://idp:8080/realms/arcod/protocol/openid-connect/token', {
  method: 'POST',
  headers: { 'content-type': 'application/x-www-form-urlencoded' },
  body: 'grant_type=password&client_id=arcod-web&username=' + process.argv[1] + '&password=' + process.argv[1]
}).then((r) => r.json()).then((j) => {
  if (!j.access_token) { console.error(JSON.stringify(j)); process.exit(1); }
  process.stdout.write(j.access_token);
});
" "$1" 2>/dev/null | tr -d "\n"
}
post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer ${2:-none}" -d "$3"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }

cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK_JS"
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo built

# The supplier ERP: stock and cost per SKU, one SKU below the threshold.
cat > "$MOCK_JS" <<'MOCK_JS'
const http = require('http');
const stock = {
  'ANN-TEE-S': { stock: 3, costCents: 9000 },
  'ANN-TEE-M': { stock: 12, costCents: 4800 },
};
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    const send = (code, value) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(value));
    };
    if (req.url === '/healthz') return send(200, { ok: true });
    if (req.url === '/erp/stock' && req.method === 'POST') {
      let payload = {};
      try { payload = JSON.parse(body || '{}'); } catch (error) {}
      const sku = String(payload.sku || '').toUpperCase();
      const row = stock[sku];
      if (!row) return send(404, { error: 'NotFound', sku });
      return send(200, { sku, stock: row.stock, costCents: row.costCents });
    }
    send(404, { error: 'NotFound' });
  });
});
server.listen(Number(process.env.MOCK_PORT || 8094), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-073-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "$MOCK/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "$MOCK/healthz" >/dev/null || fail "ERP mock did not start"

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
for url in "$BASE/healthz" "$MEDIA_BASE/healthz" "$AUDIT_BASE/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url is not healthy"
done
echo "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + ERP mock"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "anonymous create is 401"
STATUS=$(post /v1/products none '{"title":"Nope","slug":"nope","description":"x","currency":"EUR","variants":[{"sku":"N-1","title":"N","priceCents":1,"costCents":1,"stock":1}]}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS: $(cat "$BODY")"
echo "401 Unauthorized"

say "duplicate SKU rolls the whole product back"
STATUS=$(post /v1/products "$ANN" '{"title":"Rollback Tee","slug":"rollback-tee","description":"x","currency":"EUR","variants":[{"sku":"RB-1","title":"A","priceCents":1000,"costCents":500,"stock":1},{"sku":"RB-1","title":"B","priceCents":1000,"costCents":500,"stock":1}]}')
[ "$STATUS" = "409" ] || fail "duplicate SKU answered $STATUS: $(cat "$BODY")"
[ "$(J .error)" = "SkuTaken" ] || fail "duplicate SKU did not name SkuTaken"
STATUS=$(get /v1/storefront/rollback-tee)
[ "$STATUS" = "404" ] || fail "rolled-back product is visible ($STATUS)"
echo "409 SkuTaken, product absent"

say "vendor creates a product with two variants"
STATUS=$(post /v1/products "$ANN" '{"title":"Ann Tee","slug":"ann-tee","description":"organic cotton","currency":"EUR","variants":[{"sku":"ANN-TEE-S","title":"Small","priceCents":10000,"costCents":9000,"stock":8},{"sku":"ANN-TEE-M","title":"Medium","priceCents":5000,"costCents":4800,"stock":20}]}')
[ "$STATUS" = "201" ] || fail "createProduct answered $STATUS: $(cat "$BODY")"
PRODUCT=$(J .id)
[ "$(J .variantCount)" = "2" ] || fail "variantCount is not 2"
[ "$(J .phase)" = "draft" ] || fail "new product is not draft"
[ "$(J .vendorEmail)" = "ann@example.com" ] || fail "vendor email is not the token email"
echo "product $PRODUCT with 2 variants"

say "a second vendor cannot touch it and a duplicate slug is 409"
STATUS=$(post "/v1/products/$PRODUCT/variants" "$BEN" '{"sku":"BEN-1","title":"Ben","priceCents":1,"costCents":1,"stock":1}')
[ "$STATUS" = "403" ] || fail "stranger variant answered $STATUS"
STATUS=$(post /v1/products "$ANN" '{"title":"Again","slug":"ann-tee","description":"x","currency":"EUR","variants":[{"sku":"ANN-2","title":"X","priceCents":1,"costCents":1,"stock":1}]}')
[ "$STATUS" = "409" ] || fail "duplicate slug answered $STATUS"
STATUS=$(post "/v1/products/$PRODUCT/variants" "$ANN" '{"sku":"ANN-TEE-S","title":"Again","priceCents":1,"costCents":1,"stock":1}')
[ "$STATUS" = "409" ] || fail "duplicate SKU on addVariant answered $STATUS"
[ "$(J .error)" = "SkuTaken" ] || fail "addVariant did not name SkuTaken"
echo "403 stranger, 409 slug, 409 SkuTaken"

say "publish queues the Python audit"
STATUS=$(post "/v1/products/$PRODUCT/publish" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "publish answered $STATUS: $(cat "$BODY")"
[ "$(J .auditQueued)" = "true" ] || fail "publish did not queue the audit"
echo "202 accepted"

say "Python reads the S3 snapshot and flags the 800 bps margin"
STATUS=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/audit/$PRODUCT")
  [ "$STATUS" = "200" ] && break
  sleep 1
done
[ "$STATUS" = "200" ] || fail "audit did not arrive ($STATUS): $(cat "$BODY")"
[ "$(J .marginBps)" = "800" ] || fail "marginBps is $(J .marginBps), expected 800"
[ "$(J .flagged)" = "true" ] || fail "800 bps was not flagged"
[ "$(J .reportKey)" = "audit/$PRODUCT.json" ] || fail "audit report key is wrong"
echo "audit: margin 800 bps, flagged, report in S3"

say "Go validates a PNG, hashes it and writes a derivative manifest"
PNG='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII='
STATUS=$(post "/v1/products/$PRODUCT/media" "$ANN" "{\"name\":\"tee.png\",\"contentType\":\"image/png\",\"contentBase64\":\"$PNG\"}")
[ "$STATUS" = "201" ] || fail "uploadMedia answered $STATUS: $(cat "$BODY")"
MEDIA_ID=$(J .id)
STATUS=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/products/$PRODUCT/media")
  PHASE=$(J '.[0].phase // "none"')
  [ "$PHASE" = "ready" ] && break
  sleep 1
done
[ "$STATUS" = "200" ] || fail "media list answered $STATUS"
[ "$PHASE" = "ready" ] || fail "PNG media is '$PHASE', expected ready"
[ "$(J '.[0].width')" = "1" ] || fail "PNG width is not 1"
[ "$(J '.[0].height')" = "1" ] || fail "PNG height is not 1"
[ "$(J '.[0].sha256')" != "" ] || fail "PNG hash is empty"
echo "media ready: 1x1, sha256 recorded"

say "Go rejects a text file uploaded as an image"
TEXT=$(printf 'not an image' | base64 | tr -d '\n')
STATUS=$(post "/v1/products/$PRODUCT/media" "$ANN" "{\"name\":\"fake.png\",\"contentType\":\"image/png\",\"contentBase64\":\"$TEXT\"}")
[ "$STATUS" = "201" ] || fail "invalid media upload answered $STATUS: $(cat "$BODY")"
PHASE=""
for _ in $(seq 1 60); do
  get "/v1/products/$PRODUCT/media" >/dev/null
  PHASE=$(J '.[1].phase // "none"')
  [ "$PHASE" = "rejected" ] && break
  sleep 1
done
[ "$PHASE" = "rejected" ] || fail "text media is '$PHASE', expected rejected"
echo "media rejected by the Go worker"

say "the storefront is served from Redis on the second read"
STATUS=$(get /v1/storefront/ann-tee)
[ "$STATUS" = "200" ] || fail "storefront answered $STATUS: $(cat "$BODY")"
[ "$(J '.variants | length')" = "2" ] || fail "storefront lost variants"
[ "$(J .cached)" = "false" ] || fail "first storefront read is cached"
STATUS=$(get /v1/storefront/ann-tee)
[ "$(J .cached)" = "true" ] || fail "second storefront read is not cached"
echo "storefront: SQL then Redis"

say "views are one Redis counter"
STATUS=$(post "/v1/products/$PRODUCT/view" none '{}')
[ "$STATUS" = "200" ] || fail "first view answered $STATUS"
[ "$(J .views)" = "1" ] || fail "first view is not 1"
STATUS=$(post "/v1/products/$PRODUCT/view" none '{}')
[ "$(J .views)" = "2" ] || fail "second view is not 2"
echo "views: 1 then 2"

say "ERP sync moves stock, flags low stock and invalidates the cache"
STATUS=$(post "/v1/products/$PRODUCT/stock" "$ANN" '{}')
[ "$STATUS" = "200" ] || fail "syncStock answered $STATUS: $(cat "$BODY")"
[ "$(J .updated)" = "2" ] || fail "syncStock updated $(J .updated) variants"
[ "$(J .lowStock)" = "1" ] || fail "syncStock lowStock is $(J .lowStock)"
STATUS=$(get /v1/storefront/ann-tee)
[ "$STATUS" = "200" ] || fail "storefront after sync answered $STATUS"
[ "$(J .cached)" = "false" ] || fail "sync did not invalidate the storefront cache"
STOCK_S=$(J '.variants[] | select(.sku == "ANN-TEE-S") | .stock')
[ "$STOCK_S" = "3" ] || fail "ANN-TEE-S stock is $STOCK_S, expected 3"
echo "stock: 3 / 12, lowStock 1"

say "Mailpit has the low-stock and margin letters"
FOUND_LOW=""
FOUND_MARGIN=""
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  FOUND_LOW=$(jq -r '[.messages[] | select(.Subject | startswith("Low stock"))] | length' "$MAIL")
  FOUND_MARGIN=$(jq -r '[.messages[] | select(.Subject | startswith("Margin alert"))] | length' "$MAIL")
  [ "$FOUND_LOW" -ge 1 ] && [ "$FOUND_MARGIN" -ge 1 ] && break
  sleep 0.5
done
[ "$FOUND_LOW" -ge 1 ] || fail "low-stock letter is missing"
[ "$FOUND_MARGIN" -ge 1 ] || fail "margin letter is missing"
echo "letters: low stock + margin alert"

say "stats and 404s"
STATUS=$(get /v1/stats)
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .products)" = "1" ] || fail "stats products is $(J .products)"
[ "$(J .published)" = "1" ] || fail "stats published is $(J .published)"
[ "$(J .variants)" = "2" ] || fail "stats variants is $(J .variants)"
[ "$(J .media)" = "2" ] || fail "stats media is $(J .media)"
[ "$(J .audited)" = "1" ] || fail "stats audited is $(J .audited)"
[ "$(J .flagged)" = "1" ] || fail "stats flagged is $(J .flagged)"
STATUS=$(get /v1/storefront/missing)
[ "$STATUS" = "404" ] || fail "missing storefront answered $STATUS"
STATUS=$(get "/v1/audit/00000000-0000-0000-0000-000000000000")
[ "$STATUS" = "404" ] || fail "missing audit answered $STATUS"
STATUS=$(post "/v1/products/$PRODUCT/publish" "$ANN" '{}')
[ "$STATUS" = "409" ] || fail "second publish answered $STATUS"
echo "stats 1/2/2/1/1, 404 and 409"

printf "\nPASS 073-catalog-hub\n"
