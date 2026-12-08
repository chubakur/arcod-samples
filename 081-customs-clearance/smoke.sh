#!/usr/bin/env bash
# 081-customs-clearance: a customs house where the line is priced by Go, the
# party is screened by Python and the entry is decided by Node against an
# external authority mock.
# Seven systems: Postgres, Redis (queue + kv), MinIO/S3, ClickHouse, Keycloak,
# Mailpit, customs authority mock. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8093
CLASSIFIER_PORT=8094
SCREENER_PORT=8095
MOCK_PORT=9098
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-081-body.json
LOG=/tmp/arcod-081.log
MOCKLOG=/tmp/arcod-081-mock.log
RUN_PID=""
MOCK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }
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
post() { local data="${3-}"; [ -n "$data" ] || data='{}'; curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" --data-binary "$data"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- \
    "http://127.0.0.1:8025/api/v1/messages?limit=50" | jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
}
wait_health() {
  local url="$1" label="$2" code=""
  for _ in $(seq 1 240); do
    code="$(curl -s -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true)"
    [ "$code" = "200" ] && return 0
    sleep 1
  done
  tail -160 "$LOG" >&2 || true
  fail "$label did not start"
}
wait_status() {
  local id="$1" want="$2" status=""
  for _ in $(seq 1 120); do
    get "/v1/declarations/$id" "$ANN" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    case "$status" in
      rejected|inspection) [ "$want" = "cleared" ] && fail "declaration $id ended $status, wanted $want" ;;
    esac
    sleep 1
  done
  fail "declaration $id stayed $status, wanted $want"
}
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 220 >&2 || true
    tail -100 "$LOG" >&2 || true
  fi
  [ -n "$RUN_PID" ] && kill "$RUN_PID" >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
printf "%s\n" "$CHECK_OUT" | tail -1

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "customs authority mock"
node mocks/customs.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 30); do
  curl -fsS "http://127.0.0.1:$MOCK_PORT/health" >/dev/null 2>&1 && break
  sleep 1
done

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "http://localhost:$CLASSIFIER_PORT/v1/ping" "go classifier"
wait_health "http://localhost:$SCREENER_PORT/v1/ping" "python screener"
say "health: node + go + python + postgres + redis + s3 + clickhouse + keycloak + mailpit + mock"

ANN="$(token ann)"
[ -n "$ANN" ] || fail "no token for ann"

say "anonymous create is 401"
STATUS=$(post /v1/declarations none '{"importer":"x","originCountry":"DE","incoterm":"DAP","currency":"EUR"}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS"

say "register the denied-party list in S3"
node -e "
const fs = require('fs');
const parties = { parties: [
  { name: 'Volga Metals', aliases: ['Volga Metals Trading'], countries: ['TR'] },
  { name: 'Siberian Optics', aliases: ['Siberian Optics LLC'], countries: [] }
] };
fs.writeFileSync('/tmp/arcod-081-parties.json', JSON.stringify(parties));
"
STATUS=$(post /v1/parties "$ANN" "@/tmp/arcod-081-parties.json")
[ "$STATUS" = "201" ] || fail "registerParties answered $STATUS: $(cat "$BODY")"
[ "$(J .ok)" = "true" ] || fail "registerParties did not answer ok"

make_declaration() {
  local importer="$1" origin="$2"
  STATUS=$(post /v1/declarations "$ANN" "{\"importer\":\"$importer\",\"originCountry\":\"$origin\",\"incoterm\":\"DAP\",\"currency\":\"EUR\"}")
  [ "$STATUS" = "201" ] || fail "createDeclaration($importer) answered $STATUS: $(cat "$BODY")"
  DECL="$(J .id)"
  [ -n "$DECL" ] && [ "$DECL" != "null" ] || fail "no declaration id"
}
add_line() {
  local sku="$1" description="$2" qty="$3" unit="$4" weight="$5" origin="$6"
  STATUS=$(post "/v1/declarations/$DECL/lines" "$ANN" "{\"sku\":\"$sku\",\"description\":\"$description\",\"qty\":$qty,\"unitValueCents\":$unit,\"weightGrams\":$weight,\"originCountry\":\"$origin\"}")
  [ "$STATUS" = "201" ] || fail "addLine($sku) answered $STATUS: $(cat "$BODY")"
}
submit() {
  STATUS=$(post "/v1/declarations/$1/submit" "$ANN" '{}')
  [ "$STATUS" = "202" ] || fail "submit($1) answered $STATUS: $(cat "$BODY")"
}

say "clean entry: Go prices 84/85, Python finds nothing, Node clears"
make_declaration "Northwind Imports" "DE"
CLEAN="$DECL"
add_line "SP-1" "CNC spindle assembly" 2 50000 1200 "DE"
add_line "SN-2" "pressure sensor" 10 1200 40 "DE"
submit "$CLEAN"
wait_status "$CLEAN" cleared
get "/v1/declarations/$CLEAN" "$ANN" >/dev/null
[ "$(J .dutyCents)" = "5960" ] || fail "clean duty is $(J .dutyCents)"
[ "$(J .vatCents)" = "23592" ] || fail "clean vat is $(J .vatCents)"
[ "$(J .entryNumber)" = "ENT-4101" ] || fail "entry is $(J .entryNumber)"
get "/v1/declarations/$CLEAN/lines" "$ANN" >/dev/null
[ "$(jq '[.[] | select(.hsCode == "840000")] | length' "$BODY")" = "1" ] || fail "84 line was not classified"
[ "$(jq '[.[] | select(.hsCode == "850000" and .dutyCents == 960)] | length' "$BODY")" = "1" ] || fail "85 line duty is wrong"
get "/v1/declarations/$CLEAN" "$ANN" >/dev/null; echo "cleared as $(J .entryNumber), duty 5960, vat 23592"

say "the evidence CSV is a file from S3"
STATUS=$(curl -sS -o /tmp/arcod-081-evidence.csv -D /tmp/arcod-081-evidence.head -w "%{http_code}" "$BASE/v1/declarations/$CLEAN/evidence" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "evidence answered $STATUS"
grep -qi 'content-type: text/csv' /tmp/arcod-081-evidence.head || fail "evidence is not text/csv"
head -1 /tmp/arcod-081-evidence.csv | grep -q '^subject,matchedParty,score,reason' || fail "evidence header is not csv"
grep -q 'no denied party matched' /tmp/arcod-081-evidence.csv || fail "clean evidence has no verdict"
echo "evidence: $(wc -l < /tmp/arcod-081-evidence.csv | tr -d ' ') lines"

say "denied party: Python scores 100, Node stops the entry for inspection"
make_declaration "Volga Metals" "TR"
flag="$DECL"
add_line "CN-9" "dual-use spindle" 1 900000 8000 "TR"
submit "$flag"
wait_status "$flag" inspection
get "/v1/declarations/$flag/screen" "$ANN" >/dev/null
[ "$(J .riskScore)" = "100" ] || fail "screen risk is $(J .riskScore)"
[ "$(J .hits)" = "1" ] || fail "screen hits is $(J .hits)"
STATUS=$(curl -sS -o /tmp/arcod-081-flag.csv -w "%{http_code}" "$BASE/v1/declarations/$flag/evidence" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "flagged evidence answered $STATUS"
grep -q 'Volga Metals' /tmp/arcod-081-flag.csv || fail "evidence does not name the party"
echo "inspection: risk 100, no authority call"

say "the authority rejects: the status and the reason are on the declaration"
make_declaration "Reject Ltd" "CN"
reject="$DECL"
add_line "TX-3" "textile jacket" 5 2000 500 "CN"
submit "$reject"
wait_status "$reject" rejected
get "/v1/declarations/$reject" "$ANN" >/dev/null
[ "$(J .note)" = "certificate of origin missing" ] || fail "reject note is $(J .note)"
echo "rejected: $(J .note)"

say "a 503 from the authority is retried by the queue and then clears"
make_declaration "Flaky Components" "US"
flaky="$DECL"
add_line "BT-7" "battery adapter" 3 1500 90 "US"
submit "$flaky"
wait_status "$flaky" cleared
sleep 1
ATTEMPTS=$(grep -c "\"importer\":\"Flaky Components\"" "$MOCKLOG" || true)
[ "$ATTEMPTS" -ge 2 ] || fail "the authority saw $ATTEMPTS attempt(s), expected a retry"
echo "authority attempts: $ATTEMPTS (first was 503)"

say "a cleared declaration cannot be submitted again"
STATUS=$(post "/v1/declarations/$CLEAN/submit" "$ANN" '{}')
[ "$STATUS" = "409" ] || fail "resubmit answered $STATUS, expected 409"

say "analytics by HS chapter and totals"
STATUS=$(get /v1/analytics "$ANN")
[ "$STATUS" = "200" ] || fail "analytics answered $STATUS"
[ "$(jq '[.[] | select(.chapter == "84" and .dutyCents == 5000)] | length' "$BODY")" = "1" ] || fail "chapter 84 missing"
[ "$(jq '[.[] | select(.chapter == "85" and .entries == 2 and .dutyCents == 1320)] | length' "$BODY")" = "1" ] || fail "chapter 85 rollup is wrong"
echo "chapters: $(jq -r '[.[] | .chapter + "=" + (.dutyCents|tostring)] | join(", ")' "$BODY")"

say "stats and mail"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .declarations)" = "4" ] || fail "declarations $(J .declarations)"
[ "$(J .cleared)" = "2" ] || fail "cleared $(J .cleared)"
[ "$(J .inspection)" = "1" ] || fail "inspection $(J .inspection)"
[ "$(J .rejected)" = "1" ] || fail "rejected $(J .rejected)"
[ "$(J .dutyCents)" = "52520" ] || fail "duty total $(J .dutyCents)"
[ "$(J .vatCents)" = "215804" ] || fail "vat total $(J .vatCents)"
[ "$(mail_count 'cleared')" = "2" ] || fail "cleared mail count is $(mail_count 'cleared')"
[ "$(mail_count 'inspection')" = "1" ] || fail "inspection mail count is $(mail_count 'inspection')"
[ "$(mail_count 'rejected')" = "1" ] || fail "rejected mail count is $(mail_count 'rejected')"
echo "4 declarations, 2 cleared, 1 inspection, 1 rejected; 4 mails"

say "PASS: 3 runtimes, 7 systems, 4 consumers, Go pricing, Python screening, external authority with retry"
