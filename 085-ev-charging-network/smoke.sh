#!/usr/bin/env bash
# 085-ev-charging-network: a driver authorizes through the roaming hub, charges,
# Go audits the meter delta from S3, the partner posts a CDR, Python matches it,
# and a monthly operator statement is built from the same manifests. Seven
# systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the roaming-hub mock.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8095
AUDITOR_PORT=8096
SETTLER_PORT=8097
MOCK_PORT=9098
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-085-body.json
LOG=/tmp/arcod-085.log
MOCKLOG=/tmp/arcod-085-mock.log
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
" "$1" 2>/dev/null | tr -d "\\n"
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
wait_session() {
  local id="$1" token="$2" want="$3" status=""
  for _ in $(seq 1 120); do
    get "/v1/sessions/$id" "$token" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    sleep 1
  done
  fail "session $id stayed $status, wanted $want"
}
wait_cdr() {
  local external="$1" token="$2" want="$3" got=""
  for _ in $(seq 1 120); do
    get "/v1/roaming/cdrs" "$token" >/dev/null
    got="$(jq -r --arg e "$external" '.items[] | select(.externalId == $e) | .status' "$BODY" | head -1)"
    [ "$got" = "$want" ] && return 0
    sleep 1
  done
  fail "cdr $external stayed $got, wanted $want"
}
wait_invoice() {
  local id="$1" token="$2" want="$3" status=""
  for _ in $(seq 1 120); do
    get "/v1/invoices/$id" "$token" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    sleep 1
  done
  fail "invoice $id stayed $status, wanted $want"
}
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 220 >&2 || true
    tail -120 "$LOG" >&2 || true
  fi
  [ -n "$RUN_PID" ] && kill "$RUN_PID" >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod
pkill -f 'mocks/roaming.mjs' >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
printf "%s\n" "$CHECK_OUT" | tail -1

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "roaming hub mock"
node mocks/roaming.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 30); do
  curl -fsS "http://127.0.0.1:$MOCK_PORT/health" >/dev/null 2>&1 && break
  sleep 1
done

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "http://localhost:$AUDITOR_PORT/v1/ping" "go auditor"
wait_health "http://localhost:$SETTLER_PORT/v1/ping" "python settler"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + clickhouse + roaming"

OPS="$(token ops)"
ANN="$(token ann)"
BEN="$(token ben)"
ROAM="$(token roam)"
[ -n "$OPS" ] && [ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$ROAM" ] || fail "no tokens"

say "an anonymous start is 401"
STATUS=$(post /v1/sessions none '{"stationId":"x","meterStart":0,"roamingToken":"ROAM-ANN"}')
[ "$STATUS" = "401" ] || fail "anonymous start answered $STATUS"

say "the operator registers two stations"
STATUS=$(post /v1/stations "$OPS" '{"name":"Central Hub","address":"1 Market Street","powerKw":22,"priceCentsPerKwh":25,"connector":"CCS2"}')
[ "$STATUS" = "201" ] || fail "station A answered $STATUS: $(cat "$BODY")"
STATION_A="$(J .id)"
STATUS=$(post /v1/stations "$OPS" '{"name":"Harbour Point","address":"9 Quay Road","powerKw":11,"priceCentsPerKwh":30,"connector":"Type2"}')
[ "$STATUS" = "201" ] || fail "station B answered $STATUS: $(cat "$BODY")"
STATION_B="$(J .id)"
echo "stations: $STATION_A, $STATION_B"

say "the public list shows both as available"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$BASE/v1/stations")
[ "$STATUS" = "200" ] || fail "stations answered $STATUS"
[ "$(J .total)" = "2" ] || fail "station total $(J .total)"
[ "$(J '.items[0].status')" = "available" ] || fail "first station status $(J '.items[0].status')"

say "ann authorizes through the hub and claims station A"
STATUS=$(post /v1/sessions "$ANN" "{\"stationId\":\"$STATION_A\",\"meterStart\":1000,\"roamingToken\":\"ROAM-ANN\"}")
[ "$STATUS" = "201" ] || fail "start answered $STATUS: $(cat "$BODY")"
SESSION="$(J .id)"
[ "$(J .status)" = "active" ] || fail "start status $(J .status)"
[ "$(curl -sS "$BASE/v1/stations" | jq -r --arg id "$STATION_A" '.items[] | select(.id == $id) | .status')" = "charging" ] || fail "station A did not turn charging"

say "a second driver cannot claim the busy connector"
STATUS=$(post /v1/sessions "$BEN" "{\"stationId\":\"$STATION_A\",\"meterStart\":0,\"roamingToken\":\"ROAM-BEN\"}")
[ "$STATUS" = "409" ] || fail "busy station answered $STATUS, expected 409"

say "the hub refuses an unknown token with 403"
STATUS=$(post /v1/sessions "$BEN" "{\"stationId\":\"$STATION_B\",\"meterStart\":0,\"roamingToken\":\"ROAM-NO\"}")
[ "$STATUS" = "403" ] || fail "denied driver answered $STATUS, expected 403"
[ "$(curl -sS "http://127.0.0.1:$MOCK_PORT/stats" | jq -r .denied)" = "1" ] || fail "hub did not see the denial"

say "ann stops at 4800 Wh: 3800 Wh, 95 cents"
STATUS=$(post "/v1/sessions/$SESSION/stop" "$ANN" '{"meterEnd":4800}')
[ "$STATUS" = "200" ] || fail "stop answered $STATUS: $(cat "$BODY")"
[ "$(J .energyWh)" = "3800" ] || fail "energy $(J .energyWh), expected 3800"
[ "$(J .priceCents)" = "95" ] || fail "price $(J .priceCents), expected 95"
[ "$(J .status)" = "completed" ] || fail "stop status $(J .status)"
[ "$(curl -sS "$BASE/v1/stations" | jq -r --arg id "$STATION_A" '.items[] | select(.id == $id) | .status')" = "available" ] || fail "station A did not free up"

say "go audits the manifest; node settles and mails a receipt"
wait_session "$SESSION" "$ANN" settled
get "/v1/sessions/$SESSION" "$ANN" >/dev/null
[ "$(J .auditVerdict)" = "pass" ] || fail "audit verdict $(J .auditVerdict)"
[ "$(J .auditKey)" = "audits/$SESSION.json" ] || fail "audit key $(J .auditKey)"
[ "$(mail_count 'Charging receipt')" = "1" ] || fail "receipt mail count is $(mail_count 'Charging receipt')"

say "the session is owner-only"
STATUS=$(get "/v1/sessions/$SESSION" "$ANN")
[ "$STATUS" = "200" ] || fail "owner read answered $STATUS"
STATUS=$(get "/v1/sessions/$SESSION" "$BEN")
[ "$STATUS" = "403" ] || fail "stranger read answered $STATUS, expected 403"

say "the partner posts a matching CDR; python matches it"
STATUS=$(post /v1/roaming/cdrs "$ROAM" "{\"externalId\":\"OCPI-1\",\"stationId\":\"$STATION_A\",\"energyWh\":3800,\"amountCents\":95}")
[ "$STATUS" = "201" ] || fail "cdr answered $STATUS: $(cat "$BODY")"
[ "$(J .status)" = "pending" ] || fail "cdr initial status $(J .status)"
wait_cdr "OCPI-1" "$OPS" matched
STATUS=$(post /v1/roaming/cdrs "$ROAM" "{\"externalId\":\"OCPI-1\",\"stationId\":\"$STATION_A\",\"energyWh\":3800,\"amountCents\":95}")
[ "$STATUS" = "409" ] || fail "duplicate cdr answered $STATUS, expected 409"

say "a CDR with the wrong energy is disputed, not silently matched"
STATUS=$(post /v1/roaming/cdrs "$ROAM" "{\"externalId\":\"OCPI-2\",\"stationId\":\"$STATION_A\",\"energyWh\":900,\"amountCents\":95}")
[ "$STATUS" = "201" ] || fail "bad cdr answered $STATUS: $(cat "$BODY")"
wait_cdr "OCPI-2" "$OPS" disputed
[ "$(mail_count 'Roaming CDR matched')" = "1" ] || fail "matched mail count is $(mail_count 'Roaming CDR matched')"
[ "$(mail_count 'Roaming CDR disputed')" = "1" ] || fail "disputed mail count is $(mail_count 'Roaming CDR disputed')"

say "the operator statement is built by python from the manifests"
PERIOD="$(date +%Y-%m)"
STATUS=$(post /v1/settlements "$OPS" "{\"period\":\"$PERIOD\"}")
[ "$STATUS" = "202" ] || fail "settlement answered $STATUS: $(cat "$BODY")"
INVOICE="$(J .id)"
wait_invoice "$INVOICE" "$OPS" issued
get "/v1/invoices/$INVOICE" "$OPS" >/dev/null
[ "$(J .sessions)" = "1" ] || fail "invoice sessions $(J .sessions)"
[ "$(J .energyWh)" = "3800" ] || fail "invoice energy $(J .energyWh)"
[ "$(J .amountCents)" = "95" ] || fail "invoice amount $(J .amountCents)"
[ "$(J .csvKey)" != "" ] || fail "invoice csv key is empty"
[ "$(mail_count 'Statement')" = "1" ] || fail "statement mail count is $(mail_count 'Statement')"

say "clickhouse knows the same session"
STATUS=$(get "/v1/analytics?period=$PERIOD" "$OPS")
[ "$STATUS" = "200" ] || fail "analytics answered $STATUS: $(cat "$BODY")"
[ "$(J .sessions)" = "1" ] || fail "analytics sessions $(J .sessions)"
[ "$(J .energyWh)" = "3800" ] || fail "analytics energy $(J .energyWh)"
[ "$(J .amountCents)" = "95" ] || fail "analytics amount $(J .amountCents)"

say "a meter jump beyond power x time is reviewed, not settled"
STATUS=$(post /v1/sessions "$BEN" "{\"stationId\":\"$STATION_B\",\"meterStart\":0,\"roamingToken\":\"ROAM-BEN\"}")
[ "$STATUS" = "201" ] || fail "ben start answered $STATUS: $(cat "$BODY")"
BEN_SESSION="$(J .id)"
STATUS=$(post "/v1/sessions/$BEN_SESSION/stop" "$BEN" '{"meterEnd":199000}')
[ "$STATUS" = "200" ] || fail "ben stop answered $STATUS: $(cat "$BODY")"
wait_session "$BEN_SESSION" "$BEN" review
get "/v1/sessions/$BEN_SESSION" "$BEN" >/dev/null
[ "$(J .auditVerdict)" = "review" ] || fail "bad meter verdict $(J .auditVerdict)"
case "$(J .auditNotes)" in
  *"energy exceeds"*) ;;
  *) fail "audit notes do not name the ceiling: $(J .auditNotes)" ;;
esac
[ "$(mail_count 'under review')" = "1" ] || fail "review mail count is $(mail_count 'under review')"

say "stats are an operator fact"
STATUS=$(get /v1/stats "$OPS")
[ "$STATUS" = "200" ] || fail "operator stats answered $STATUS"
[ "$(J .stations)" = "2" ] || fail "stats stations $(J .stations)"
[ "$(J .sessions)" = "2" ] || fail "stats sessions $(J .sessions)"
[ "$(J .matchedCdrs)" = "1" ] || fail "stats matched $(J .matchedCdrs)"
[ "$(J .disputedCdrs)" = "1" ] || fail "stats disputed $(J .disputedCdrs)"
[ "$(J .energyWh)" = "202800" ] || fail "stats energy $(J .energyWh)"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "403" ] || fail "driver stats answered $STATUS, expected 403"

say "PASS: 3 runtimes, 7 systems, 6 jobs, the hub authorizes, go audits, python matches and settles, clickhouse agrees"
