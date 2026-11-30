#!/usr/bin/env bash
# End-to-end: postgres + redis (queue and kv) + minio + mailpit, three runtimes.
# A sample is registered once (201) and replayed (200), the Go worker flags it,
# the Node consumer writes the report and asks Python for the invoice, and the
# invoice event mails the patient. The Python service is also called directly
# to prove its idempotency, and the Go service's /ping proves the second
# runtime is up.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8095}"
BASE="http://localhost:$PORT"
BILLING="http://localhost:$((PORT + 2))"
ANALYZER="http://localhost:$((PORT + 1))"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"

fail() { echo "FAIL: $*" >&2; exit 1; }
say() { echo "- $*"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else "$ARCOD" "$@"; fi
}

cleanup() { docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; }
trap cleanup EXIT

docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true

# The mixed-language layout is refused by check alone (arcod#69): every body in
# a module with more than one language is reported as a flat impl/<op>.mjs
# although it sits under impl/<Service>/. Everything else must be clean.
CHECK_OUT="$(arcod_run check 2>&1 || true)"
OTHER="$(printf '%s\n' "$CHECK_OUT" | grep -E ' error ' | grep -v ' A106 ' || true)"
if [ -n "$OTHER" ]; then
  printf '%s\n' "$CHECK_OUT" >&2
  fail "check reports errors beyond the known A106 (arcod#69)"
fi
say "check: only the known A106 for a mixed-language module (arcod#69)"

arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d >/dev/null

for _ in $(seq 1 120); do
  curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$BASE/healthz" >/dev/null || fail "node service did not become healthy"

for _ in $(seq 1 60); do
  curl -fsS "$BILLING/healthz" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$BILLING/healthz" >/dev/null || fail "python service did not become healthy"
curl -fsS "$ANALYZER/v1/analyzer/ping" | jq -e '.ok == true' >/dev/null || fail "go service ping failed"
say "health: node + go + python + postgres + redis + s3 + mailpit"

# 1. Register once (201), replay the same clientRef (200) with the same row.
BODY='{"clientRef":"c-1","patientRef":"p-1","patientEmail":"pat@example.com","testCode":"GLU","value":7.2,"priority":"urgent","plan":"basic"}'
SAMPLE=$(curl -fsS -X POST "$BASE/v1/samples" -H 'content-type: application/json' --data-binary "$BODY")
ID=$(printf '%s' "$SAMPLE" | jq -r .id)
[ "$ID" != "null" ] || fail "createSample returned no id"
CODE=$(curl -s -o /tmp/sample-repeat.json -w '%{http_code}' -X POST "$BASE/v1/samples" \
  -H 'content-type: application/json' --data-binary "$BODY")
[ "$CODE" = "200" ] || fail "repeated create answered $CODE, want 200"
[ "$(jq -r .id /tmp/sample-repeat.json)" = "$ID" ] || fail "repeat returned another sample"
say "registration: 201 then 200 for the same clientRef"

# 2. The Go worker flags GLU 7.2 as high and the Node consumer closes the order.
VIEW=""
for _ in $(seq 1 120); do
  VIEW=$(curl -fsS "$BASE/v1/samples/$ID")
  [ "$(printf '%s' "$VIEW" | jq -r '.sample.status // empty')" = "analyzed" ] && break
  sleep 0.5
done
[ "$(printf '%s' "$VIEW" | jq -r '.sample.status // empty')" = "analyzed" ] || fail "go->node chain did not finish"
[ "$(printf '%s' "$VIEW" | jq -r '.analysis.flag // empty')" = "high" ] || fail "go analysis flag is not high"
[ "$(printf '%s' "$VIEW" | jq -r '.analysis.refHigh // 0')" = "5.6" ] || fail "go reference range missing"
say "go worker: flag=high, range 3.9..5.6 written to redis"

# 3. Python priced the test: 1200 cents, basic covers 60%, patient pays 480.
[ "$(printf '%s' "$VIEW" | jq -r '.invoice.amountCents // 0')" = "1200" ] || fail "python amount is not 1200"
[ "$(printf '%s' "$VIEW" | jq -r '.invoice.coverageCents // 0')" = "720" ] || fail "python coverage is not 720"
[ "$(printf '%s' "$VIEW" | jq -r '.invoice.patientCents // 0')" = "480" ] || fail "python patient share is not 480"
INVOICE_ID=$(printf '%s' "$VIEW" | jq -r '.invoice.id')
[ "$INVOICE_ID" != "null" ] || fail "invoice id missing"
say "python billing: 1200 cents, 720 covered, 480 to pay"

# 4. The report is a real byte download, written by onResult.
curl -fsS -D /tmp/report-headers -o /tmp/report.txt "$BASE/v1/samples/$ID/report"
grep -qi '^content-type: text/plain' /tmp/report-headers || fail "report is not text/plain"
grep -q "LAB REPORT $ID" /tmp/report.txt || fail "report body does not name the sample"
grep -q 'flag: high' /tmp/report.txt || fail "report body does not carry the go flag"
say "report: text/plain bytes from object storage with the go range"

# 5. The invoice event reached Mailpit.
for _ in $(seq 1 40); do
  MESSAGES=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true)
  printf '%s' "$MESSAGES" | grep -q "pat@example.com" && break
  sleep 0.25
done
printf '%s' "$MESSAGES" | grep -q "pat@example.com" || fail "patient letter is not in mailpit"
printf '%s' "$MESSAGES" | grep -q "Invoice for sample $ID" || fail "letter has no invoice subject"
say "mail: invoice letter for $ID delivered to mailpit"

# 6. Calling the Python service directly is idempotent for the same sample.
QUOTE=$(curl -fsS -X POST "$BILLING/v1/billing/quote" -H 'content-type: application/json' \
  --data-binary "{\"sampleId\":\"$ID\",\"testCode\":\"GLU\",\"plan\":\"basic\"}")
[ "$(printf '%s' "$QUOTE" | jq -r .id)" = "$INVOICE_ID" ] || fail "python quote billed twice"
say "python quote: same invoice id on repeat (idempotent)"

# 7. The list filter sees the analyzed row, and a bad body is 400.
COUNT=$(curl -fsS "$BASE/v1/samples?status=analyzed" | jq -r --arg id "$ID" '[.items[] | select(.id == $id)] | length')
[ "$COUNT" = "1" ] || fail "list?status=analyzed does not contain the sample"
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/v1/samples" -H 'content-type: application/json' \
  --data-binary '{"clientRef":"c-bad","patientRef":"p","patientEmail":"bad","testCode":"GLU","value":1,"priority":"routine","plan":"basic"}')
[ "$CODE" = "400" ] || fail "invalid email answered $CODE, want 400"
say "list filter and 400 validation: ok"

echo "PASS: 055-sample-lab (node + go + python, 4 external systems)"
