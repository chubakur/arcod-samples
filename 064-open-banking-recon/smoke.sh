#!/usr/bin/env bash
# 064-open-banking-recon: Postgres accounts/payments/transactions, Redis queue
# and kv, S3 reports, Keycloak, Mailpit and a bank mock. The bank webhook goes
# through a Go screener and a Python normalizer before the Node edge matches it.
# Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8131}"
BASE="http://localhost:$PORT"
GO_BASE="http://localhost:${GO_PORT:-8132}"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-064-body.json
BANK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  [ -n "$BANK_PID" ] && kill "$BANK_PID" >/dev/null 2>&1 || true
}
trap cleanup EXIT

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
post_anon() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -d "$2"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
mail_count() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true; }

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "mock bank"
node mock-bank.mjs >/tmp/arcod-064-bank.log 2>&1 &
BANK_PID=$!
for _ in $(seq 1 20); do
  curl -s -o /dev/null "http://localhost:9099/v1/tx/TX1" && break
  sleep 0.25
done
echo "bank mock pid $BANK_PID"

say "check"
arcod_run check | tail -2

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo "built"

say "up"
docker compose -f "$COMPOSE" up -d >/dev/null
for _ in $(seq 1 120); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" || true)" = "200" ] && break
  sleep 1
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz")" = "200" ] || fail "node service is not healthy"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$GO_BASE/healthz")" = "200" ] || fail "go service is not healthy"
echo "health: node + go + python + postgres + redis + s3 + keycloak + mailpit"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "account"
C=$(post_anon /v1/accounts '{"name":"Anonymous","iban":"FR7630006000011234567890189","currency":"EUR","ownerEmail":"x@y.test"}')
[ "$C" = "401" ] || fail "anonymous createAccount answered $C"
C=$(post /v1/accounts "$ANN" '{"name":"Acme Treasury","iban":"DE89370400440532013000","currency":"EUR","ownerEmail":"owner@acme.test"}')
[ "$C" = "201" ] || fail "createAccount answered $C: $(cat "$BODY")"
AID=$(J .id)
[ "$(J .currency)" = "EUR" ] || fail "account currency is $(J .currency)"
C=$(post /v1/accounts "$ANN" '{"name":"Copy","iban":"DE89370400440532013000","currency":"EUR","ownerEmail":"x@acme.test"}')
[ "$C" = "409" ] || fail "duplicate IBAN answered $C"
say "account: $AID, duplicate IBAN 409, anonymous 401"

say "payments"
C=$(post "/v1/accounts/$AID/payments" "$ANN" '{"reference":"1001","amountCents":12000,"currency":"EUR","counterparty":"Vendor One","dueDate":"2026-12-10T00:00:00Z"}')
[ "$C" = "201" ] || fail "payment 1001 answered $C: $(cat "$BODY")"
C=$(post "/v1/accounts/$AID/payments" "$ANN" '{"reference":"1002","amountCents":8000,"currency":"EUR","counterparty":"Vendor Two","dueDate":"2026-12-10T00:00:00Z"}')
[ "$C" = "201" ] || fail "payment 1002 answered $C"
C=$(post "/v1/accounts/$AID/payments" "$ANN" '{"reference":"1003","amountCents":5000,"currency":"EUR","counterparty":"Vendor Three","dueDate":"2026-12-10T00:00:00Z"}')
[ "$C" = "201" ] || fail "payment 1003 answered $C"
C=$(post "/v1/accounts/$AID/payments" "$ANN" '{"reference":"1001","amountCents":1,"currency":"EUR","counterparty":"Copy","dueDate":"2026-12-10T00:00:00Z"}')
[ "$C" = "409" ] || fail "duplicate reference answered $C"
say "payments: 1001/1002/1003 expected, duplicate reference 409"

say "webhooks"
TXID=""
for spec in "TX1| inv/1001 |12000|EUR" "TX2|INV-1001|12000|EUR" "TX3|1002|8000|EUR" "TX4|1003|5000|USD" "TX5|9999|7777|EUR"; do
  IFS='|' read -r ext ref amount currency <<< "$spec"
  C=$(post_anon "/v1/bank/$AID/tx" "{\"externalId\":\"$ext\",\"bankRef\":\"$ref\",\"amountCents\":$amount,\"currency\":\"$currency\",\"counterparty\":\"ACME Supplies\",\"valueDate\":\"2026-12-01\"}")
  [ "$C" = "200" ] || fail "webhook $ext answered $C: $(cat "$BODY")"
  [ "$(J .externalId)" = "$ext" ] || fail "webhook $ext returned $(J .externalId)"
  if [ "$ext" = "TX1" ]; then TXID=$(J .id); fi
done
C=$(post_anon "/v1/bank/$AID/tx" '{"externalId":"TX1","bankRef":" inv/1001 ","amountCents":12000,"currency":"EUR","counterparty":"ACME Supplies","valueDate":"2026-12-01"}')
[ "$C" = "200" ] || fail "replayed webhook answered $C"
[ "$(J .id)" = "$TXID" ] || fail "replayed webhook created a new row"
C=$(post_anon /v1/bank/does-not-exist/tx '{"externalId":"TX9","bankRef":"1","amountCents":1,"currency":"EUR","counterparty":"x","valueDate":"2026-12-01"}')
[ "$C" = "404" ] || fail "unknown account webhook answered $C"
say "webhooks: five transactions, replay returns the same row, unknown account 404"

say "pipeline (go dedup -> python normalize)"
READY=""
for _ in $(seq 1 120); do
  C=$(get "/v1/accounts/$AID/transactions" "$ANN")
  [ "$C" = "200" ] || fail "transactions answered $C"
  READY=$(J '[.[] | select(.phase == "normalized")] | length')
  [ "$READY" = "5" ] && break
  sleep 0.25
done
[ "$READY" = "5" ] || fail "only $READY of 5 transactions reached normalized"
R1=$(J '[.[] | select(.externalId == "TX1")][0].normalizedRef')
R2=$(J '[.[] | select(.externalId == "TX2")][0].normalizedRef')
R3=$(J '[.[] | select(.externalId == "TX3")][0].normalizedRef')
R4=$(J '[.[] | select(.externalId == "TX4")][0].normalizedRef')
R5=$(J '[.[] | select(.externalId == "TX5")][0].normalizedRef')
[ "$R1" = "1001" ] || fail "TX1 normalizedRef is $R1"
[ "$R2" = "1001" ] || fail "TX2 normalizedRef is $R2"
[ "$R3" = "1002" ] || fail "TX3 normalizedRef is $R3"
[ "$R4" = "1003" ] || fail "TX4 normalizedRef is $R4"
[ "$R5" = "9999" ] || fail "TX5 normalizedRef is $R5"
F2=$(J '[.[] | select(.externalId == "TX2")][0].flags')
F4=$(J '[.[] | select(.externalId == "TX4")][0].flags')
S2=$(J '[.[] | select(.externalId == "TX2")][0].riskScore')
[ "$F2" = "duplicate_reference" ] || fail "TX2 flags are $F2"
[ "$F4" = "currency_mismatch" ] || fail "TX4 flags are $F4"
[ "$S2" = "60" ] || fail "TX2 riskScore is $S2"
FEE=$(J '[.[] | select(.externalId == "TX3")][0].feeCents')
[ "$FEE" = "50" ] || fail "TX3 fee is $FEE"
say "pipeline: go flagged the duplicate (risk $S2), python normalized five refs and set the 50-cent floor"

say "reconcile"
C=$(post "/v1/accounts/$AID/reconcile" "$ANN" '{"period":"2026-12"}')
[ "$C" = "201" ] || fail "startReconcile answered $C: $(cat "$BODY")"
RID=$(J .id)
PHASE=""
for _ in $(seq 1 120); do
  C=$(get "/v1/runs/$RID" "$ANN")
  [ "$C" = "200" ] || fail "run answered $C"
  PHASE=$(J .phase)
  [ "$PHASE" = "done" ] && break
  sleep 0.25
done
[ "$PHASE" = "done" ] || fail "run stayed $PHASE"
[ "$(J .matched)" = "2" ] || fail "matched is $(J .matched)"
[ "$(J .exceptions)" = "3" ] || fail "exceptions is $(J .exceptions)"
[ "$(J .amountCents)" = "20000" ] || fail "matched amount is $(J .amountCents)"
C=$(get "/v1/runs/$RID" "$BEN"); [ "$C" = "403" ] || fail "another user read the run: $C"
C=$(get "/v1/accounts/$AID/transactions" "$BEN"); [ "$C" = "403" ] || fail "another user read transactions: $C"
say "reconcile: 2 matched, 3 exceptions, 20000 cents, other user 403"

say "report"
curl -sS -D /tmp/arcod-064-headers -o /tmp/arcod-064.csv "$BASE/v1/runs/$RID/report" -H "authorization: Bearer $ANN"
grep -qi '^content-type: text/csv' /tmp/arcod-064-headers || fail "report is not text/csv"
grep -q '^txId,externalId,reason,detail' /tmp/arcod-064.csv || fail "report has no header"
grep -q 'TX2.*duplicate_reference' /tmp/arcod-064.csv || fail "report has no duplicate_reference row"
grep -q 'TX4.*currency_mismatch' /tmp/arcod-064.csv || fail "report has no currency_mismatch row"
grep -q 'TX5.*no_expected_payment' /tmp/arcod-064.csv || fail "report has no no_expected_payment row"
grep -q 'bank risk 82' /tmp/arcod-064.csv || fail "report does not carry the bank detail"
C=$(get "/v1/runs/$RID/report" "$BEN"); [ "$C" = "403" ] || fail "another user downloaded the report: $C"
say "report: text/csv from S3, 3 exception rows, bank detail attached"

say "mail"
LETTER=""
for _ in $(seq 1 80); do
  LETTER=$(mail_count)
  printf '%s' "$LETTER" | grep -q "Reconciliation 2026-12 for Acme Treasury" && break
  sleep 0.25
done
printf '%s' "$LETTER" | grep -q "Reconciliation 2026-12 for Acme Treasury" || fail "digest letter is not in mailpit"
printf '%s' "$LETTER" | grep -q "exceptions: 3" || fail "digest does not carry the exception count"
say "mail: digest to owner@acme.test"

say "PASS"
echo "PASS: 064-open-banking-recon (node + go + python, 6 external systems)"
