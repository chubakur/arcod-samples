#!/usr/bin/env bash
# 069-proxy-cache: Redis cache + ClickHouse metrics + one upstream API.
# Fresh -> hit, stale -> stale + background refresh, cold -> miss. A delayed
# prefetch proves queuePublishLater. Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8097}"
MOCK_PORT="${MOCK_PORT:-8096}"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-069-body.json
MOCK_JS="/tmp/arcod-069-mock-$$.cjs"
MOCK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }
ASSERT() { J "$1" >/dev/null 2>&1 || fail "expected $1 in $(cat "$BODY")"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK_JS"
}
trap cleanup EXIT

post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -d "$2"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1"; }

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
echo "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo "built"

cat > "$MOCK_JS" <<'MOCK_JS'
const http = require('http');
let calls = 0;
const server = http.createServer((req, res) => {
  if (req.url === '/healthz') { res.writeHead(200, {'content-type':'application/json'}); return res.end('{"ok":true}'); }
  const m = String(req.url).match(/^\/quote\/([^?]+)/);
  if (!m) { res.writeHead(404); return res.end('{"error":"not found"}'); }
  calls += 1;
  const symbol = decodeURIComponent(m[1]);
  const body = { symbol, price: 100 + calls, currency: 'USD', asOf: new Date().toISOString() };
  res.writeHead(200, {'content-type':'application/json'});
  res.end(JSON.stringify(body));
});
server.listen(Number(process.env.MOCK_PORT || 8096), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-069-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "http://localhost:$MOCK_PORT/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "http://localhost:$MOCK_PORT/healthz" >/dev/null || fail "upstream mock did not start"

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
READY=""
for _ in $(seq 1 180); do
  if [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/v1/ping" || true)" = "200" ]; then READY=1; break; fi
  sleep 1
done
[ -n "$READY" ] || fail "$BASE/v1/ping is not healthy"
echo "health: node + redis + clickhouse + upstream"

say "cold, then fresh"
C=$(get /v1/quotes/AAPL); [ "$C" = "200" ] || fail "quote answered $C"
ASSERT '.cache == "miss"'
P1=$(J .price)
C=$(get /v1/quotes/AAPL); [ "$C" = "200" ] || fail "second quote answered $C"
ASSERT '.cache == "hit"'
[ "$(J .price)" = "$P1" ] || fail "hit changed the price"

say "stale and refresh"
sleep 4
C=$(get /v1/quotes/AAPL); [ "$C" = "200" ] || fail "stale quote answered $C"
ASSERT '.cache == "stale"'
[ "$(J .price)" = "$P1" ] || fail "stale dropped the old price"
sleep 2
C=$(get /v1/quotes/AAPL); [ "$C" = "200" ] || fail "refreshed quote answered $C"
ASSERT '.cache == "hit"'
P4=$(J .price)
[ "$P4" -gt "$P1" ] || fail "refresh did not replace the price ($P1 -> $P4)"

say "delayed prefetch"
C=$(post /v1/prefetch/MSFT '{"afterSeconds":2}'); [ "$C" = "202" ] || fail "prefetch answered $C"
ASSERT '.scheduled == true'
sleep 3
C=$(get /v1/quotes/MSFT); [ "$C" = "200" ] || fail "prefetched quote answered $C"
ASSERT '.cache == "hit"'

say "metrics"
C=$(get /v1/stats); [ "$C" = "200" ] || fail "stats answered $C"
for outcome in hit miss stale refresh; do
  jq -e --arg o "$outcome" 'map(select(.outcome == $o)) | length > 0 and .[0].events > 0' "$BODY" >/dev/null     || fail "no $outcome rows in $(cat "$BODY")"
done
echo "stats: hit/miss/stale/refresh present"

say "PASS"
