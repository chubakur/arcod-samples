#!/usr/bin/env bash
# End-to-end: postgres + redis queue + clickhouse + minio + mailpit + a host
# payment mock. A usage event is accepted once and replayed with 200, the Node
# consumer appends it to ClickHouse, the month close aggregates it, Go prices
# it, Python renders the tax and body, the invoice bytes land in S3, the
# letter in Mailpit, and the charge consumer survives one 503 from the mock.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
RATER_PORT="$((PORT + 1))"
DOCS_PORT="$((PORT + 2))"
PAY_PORT="$((PORT + 3))"
BASE="http://localhost:$PORT"
RATER="http://localhost:$RATER_PORT"
DOCS="http://localhost:$DOCS_PORT"
PAY="http://localhost:$PAY_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"
MOCK="/tmp/arcod-payment-mock-$$.mjs"
MOCK_PID=""

fail() { echo "FAIL: $*" >&2; exit 1; }
say() { echo "- $*"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else "$ARCOD" "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 160 >&2 || true
  fi
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK"
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

cat > "$MOCK" <<'MOCK_JS'
import http from 'node:http';
const attempts = new Map();
const server = http.createServer((req, res) => {
  const send = (code, body) => {
    res.writeHead(code, { 'content-type': 'application/json' });
    res.end(JSON.stringify(body));
  };
  if (req.method === 'GET' && req.url === '/stats') {
    return send(200, { calls: [...attempts.values()].reduce((a, b) => a + b, 0), byInvoice: Object.fromEntries(attempts) });
  }
  if (req.method !== 'POST' || req.url !== '/v1/charge') return send(404, { error: 'not found' });
  let raw = '';
  req.on('data', (chunk) => { raw += chunk; });
  req.on('end', () => {
    let body = {};
    try { body = JSON.parse(raw); } catch {}
    const id = String(body.invoiceId || '');
    if (!id) return send(400, { error: 'invoiceId' });
    const n = (attempts.get(id) || 0) + 1;
    attempts.set(id, n);
    if (n === 1) return send(503, { error: 'processor warming up' });
    send(200, { ref: 'pay-' + id + '-' + n });
  });
});
server.listen(Number(process.env.PAY_PORT || 8099), '0.0.0.0');
MOCK_JS
PAY_PORT="$PAY_PORT" node "$MOCK" >/tmp/arcod-payment-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true

for _ in $(seq 1 40); do
  curl -fsS "$PAY/stats" >/dev/null 2>&1 && break
  sleep 0.25
done
curl -fsS "$PAY/stats" >/dev/null || fail "payment mock did not start"

docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true

# A mixed-language module is expected to warn W050 on the Go bodies (the body
# is found by the Go kit but the check only looks for .mjs). Errors are fatal.
CHECK_OUT="$(arcod_run check 2>&1 || true)"
OTHER="$(printf '%s\n' "$CHECK_OUT" | grep -E ' error ' || true)"
if [ -n "$OTHER" ]; then
  printf '%s\n' "$CHECK_OUT" >&2
  fail "check reports errors"
fi
say "check: 0 errors (W050 on Go bodies is the known mixed-language warning)"

arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d >/dev/null

for _ in $(seq 1 120); do
  curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$BASE/healthz" >/dev/null || fail "node service did not become healthy"
for _ in $(seq 1 60); do
  curl -fsS "$RATER/v1/rater/ping" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$RATER/v1/rater/ping" | jq -e '.ok == true' >/dev/null || fail "go rater ping failed"
for _ in $(seq 1 60); do
  curl -fsS "$DOCS/healthz" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$DOCS/healthz" >/dev/null || fail "python documents service did not become healthy"

# The compiler writes the ClickHouse DDL but does not apply it from the host
# before the container exists; a fresh volume needs it once.
docker compose -f "$COMPOSE" exec -T clickhouse \
  clickhouse-client --user arcod --password arcod --multiquery \
  < .arcod/build/clickhouse/schema.sql || fail "clickhouse schema was not applied"
say "health: node + go + python + postgres + redis + s3 + clickhouse + mailpit + payment mock"

# 1. Create the tenant; the same slug is 409.
ACC=$(curl -fsS -X POST "$BASE/v1/accounts" -H 'content-type: application/json' \
  --data-binary '{"slug":"acme","name":"Acme GmbH","email":"billing@acme.test","plan":"starter"}')
AID=$(printf '%s' "$ACC" | jq -r .id)
[ "$AID" != "null" ] || fail "createAccount returned no id"
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/v1/accounts" -H 'content-type: application/json' \
  --data-binary '{"slug":"acme","name":"Other","email":"other@acme.test","plan":"starter"}')
[ "$CODE" = "409" ] || fail "duplicate slug answered $CODE, want 409"
say "account: created, duplicate slug 409"

# 2. Three usage events, one replay, one bad metric.
post_usage() {
  curl -fsS -X POST "$BASE/v1/usage" -H 'content-type: application/json' --data-binary "$1"
}
E1=$(post_usage "{\"eventId\":\"e-1\",\"accountId\":\"$AID\",\"metric\":\"api_calls\",\"quantity\":15000,\"at\":\"2026-11-05T10:00:00Z\"}")
E2=$(post_usage "{\"eventId\":\"e-2\",\"accountId\":\"$AID\",\"metric\":\"storage_gb\",\"quantity\":20,\"at\":\"2026-11-06T10:00:00Z\"}")
E3=$(post_usage "{\"eventId\":\"e-3\",\"accountId\":\"$AID\",\"metric\":\"egress_gb\",\"quantity\":50,\"at\":\"2026-11-07T10:00:00Z\"}")
[ "$(printf '%s' "$E1" | jq -r .id)" != "null" ] || fail "usage e-1 has no id"
[ "$(printf '%s' "$E2" | jq -r .id)" != "null" ] || fail "usage e-2 has no id"
[ "$(printf '%s' "$E3" | jq -r .id)" != "null" ] || fail "usage e-3 has no id"
CODE=$(curl -s -o /tmp/usage-repeat.json -w '%{http_code}' -X POST "$BASE/v1/usage" -H 'content-type: application/json' \
  --data-binary "{\"eventId\":\"e-1\",\"accountId\":\"$AID\",\"metric\":\"api_calls\",\"quantity\":15000,\"at\":\"2026-11-05T10:00:00Z\"}")
[ "$CODE" = "200" ] || fail "replayed event answered $CODE, want 200"
[ "$(jq -r .id /tmp/usage-repeat.json)" = "$(printf '%s' "$E1" | jq -r .id)" ] || fail "replay created a second row"
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/v1/usage" -H 'content-type: application/json' \
  --data-binary "{\"eventId\":\"e-bad\",\"accountId\":\"$AID\",\"metric\":\"seats\",\"quantity\":1,\"at\":\"2026-11-05T10:00:00Z\"}")
[ "$CODE" = "400" ] || fail "bad metric answered $CODE, want 400"
say "usage: 3 accepted, replay 200 with the same id, bad metric 400"

# 3. The consumer appends them to ClickHouse; the typed read sums by metric.
SUMMARY=""
for _ in $(seq 1 120); do
  SUMMARY=$(curl -fsS "$BASE/v1/accounts/$AID/usage?from=2026-11-01T00:00:00Z&to=2026-12-01T00:00:00Z")
  [ "$(printf '%s' "$SUMMARY" | jq '.totals | length')" = "3" ] && break
  sleep 0.5
done
[ "$(printf '%s' "$SUMMARY" | jq -r '.totals[] | select(.metric == "api_calls") | .quantity')" = "15000" ] || fail "api_calls total is wrong: $SUMMARY"
[ "$(printf '%s' "$SUMMARY" | jq -r '.totals[] | select(.metric == "storage_gb") | .quantity')" = "20" ] || fail "storage_gb total is wrong: $SUMMARY"
[ "$(printf '%s' "$SUMMARY" | jq -r '.totals[] | select(.metric == "egress_gb") | .quantity')" = "50" ] || fail "egress_gb total is wrong: $SUMMARY"
say "clickhouse: consumer appended 3 rows, typed select sums 15000/20/50"

# 4. Close November once, replay it, and wait for the whole chain.
P=$(curl -fsS -X POST "$BASE/v1/accounts/$AID/periods" -H 'content-type: application/json' --data-binary '{"period":"2026-11"}')
PID=$(printf '%s' "$P" | jq -r .id)
[ "$PID" != "null" ] || fail "closePeriod returned no id"
CODE=$(curl -s -o /tmp/period-repeat.json -w '%{http_code}' -X POST "$BASE/v1/accounts/$AID/periods" \
  -H 'content-type: application/json' --data-binary '{"period":"2026-11"}')
[ "$CODE" = "200" ] || fail "repeated close answered $CODE, want 200"
[ "$(jq -r .id /tmp/period-repeat.json)" = "$PID" ] || fail "repeat close queued a second period"
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/v1/accounts/$AID/periods" \
  -H 'content-type: application/json' --data-binary '{"period":"2026-13"}')
[ "$CODE" = "400" ] || fail "bad period answered $CODE, want 400"
say "close: queued once, replay 200 with the same period, bad month 400"

for _ in $(seq 1 180); do
  P=$(curl -fsS "$BASE/v1/periods/$PID")
  [ "$(printf '%s' "$P" | jq -r .status)" = "closed" ] && break
  sleep 0.5
done
[ "$(printf '%s' "$P" | jq -r .status)" = "closed" ] || fail "period stuck in $(printf '%s' "$P" | jq -r .status)"
IID=$(printf '%s' "$P" | jq -r .invoiceId)
[ "$IID" != "null" ] || fail "closed period has no invoice"
INV=$(curl -fsS "$BASE/v1/invoices/$IID")
say "settle: period closed, invoice $IID"

# 5. Go pricing: starter includes 10k calls, 5 GB, 10 GB.
#   5000*20/1000=100, 15*10=150, 40*5=200 -> 450 + 90 tax = 540.
[ "$(printf '%s' "$INV" | jq -r .apiCents)" = "100" ] || fail "apiCents is $(printf '%s' "$INV" | jq -r .apiCents)"
[ "$(printf '%s' "$INV" | jq -r .storageCents)" = "150" ] || fail "storageCents is $(printf '%s' "$INV" | jq -r .storageCents)"
[ "$(printf '%s' "$INV" | jq -r .egressCents)" = "200" ] || fail "egressCents is $(printf '%s' "$INV" | jq -r .egressCents)"
[ "$(printf '%s' "$INV" | jq -r .subtotalCents)" = "450" ] || fail "subtotalCents is $(printf '%s' "$INV" | jq -r .subtotalCents)"
[ "$(printf '%s' "$INV" | jq -r .taxCents)" = "90" ] || fail "taxCents is $(printf '%s' "$INV" | jq -r .taxCents)"
[ "$(printf '%s' "$INV" | jq -r .totalCents)" = "540" ] || fail "totalCents is $(printf '%s' "$INV" | jq -r .totalCents)"
say "pricing: go 100+150+200, python tax 90, total 540 cents"

# 6. The printable invoice is a real byte download from S3.
curl -fsS -D /tmp/invoice-headers -o /tmp/invoice.txt "$BASE/v1/invoices/$IID/file"
grep -qi '^content-type: text/plain' /tmp/invoice-headers || fail "invoice is not text/plain"
grep -q "INVOICE 2026-11" /tmp/invoice.txt || fail "invoice body has no period"
grep -q "total:      540 cents" /tmp/invoice.txt || fail "invoice body has no total"
say "file: text/plain invoice bytes from S3 with the python layout"

# 7. The letter reached Mailpit.
MESSAGES=""
for _ in $(seq 1 60); do
  MESSAGES=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true)
  printf '%s' "$MESSAGES" | grep -q "billing@acme.test" && break
  sleep 0.25
done
printf '%s' "$MESSAGES" | grep -q "billing@acme.test" || fail "invoice letter is not in mailpit"
printf '%s' "$MESSAGES" | grep -q "Invoice 2026-11 for acme" || fail "letter has no invoice subject"
say "mail: invoice letter for acme delivered to mailpit"

# 8. The charge consumer paid after the mock's first 503.
PAID=""
for _ in $(seq 1 180); do
  INV=$(curl -fsS "$BASE/v1/invoices/$IID")
  [ "$(printf '%s' "$INV" | jq -r .status)" = "paid" ] && break
  sleep 0.5
done
[ "$(printf '%s' "$INV" | jq -r .status)" = "paid" ] || fail "invoice stuck in $(printf '%s' "$INV" | jq -r .status)"
REF=$(printf '%s' "$INV" | jq -r .paymentRef)
[ "$REF" = "pay-$IID-2" ] || fail "payment ref is $REF, want the second attempt"
CALLS=$(curl -fsS "$PAY/stats" | jq -r --arg id "$IID" '.byInvoice[$id] // 0')
[ "$CALLS" = "2" ] || fail "payment mock saw $CALLS calls, want 2"
say "charge: first 503 retried, paid on attempt 2 ($REF)"

# 9. Unknown invoice is 404.
CODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/v1/invoices/00000000-0000-4000-8000-000000000000")
[ "$CODE" = "404" ] || fail "unknown invoice answered $CODE, want 404"
say "404: unknown invoice"

echo "PASS: 056-usage-billing (node + go + python, 6 external systems)"
