#!/usr/bin/env bash
# 097-colocation-guard: data-center colocation power guard and overage billing.
# Node Api door and SQL writer, Go Metering consumer on S3 NDJSON, Python
# Settlement consumer calling the UtilityMeter tariff service and writing CSV
# and ClickHouse PowerMetric. Seven external systems: PostgreSQL, Redis
# (cache + queue), MinIO/S3, Keycloak, Mailpit, ClickHouse and UtilityMeter.
# Three languages, three consumers.
set -euo pipefail
cd "$(dirname "$0")"

PORT=8098
METERING_PORT=8099
SETTLEMENT_PORT=8100
MOCK_PORT=9097
BASE="http://localhost:$PORT"
MOCK="http://127.0.0.1:$MOCK_PORT"
MOCKLOG=/tmp/arcod-097-mock.log
MOCK_PID=""
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-097-body.json
LOG=/tmp/arcod-097.log

say() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }
arcod_run() {
  if [ -n "${ARCOD_JS:-}" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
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
" "$1" 2>/dev/null
}
post() { local data="$3"; [ -n "$data" ] || data='{}'; curl -sS -o "$BODY" -w '%{http_code}' -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" --data-binary "$data"; }
get() { curl -sS -o "$BODY" -w '%{http_code}' "$BASE$1" -H "authorization: Bearer $2"; }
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
wait_batch() {
  local id="$1" wanted="$2" state=""
  for _ in $(seq 1 180); do
    get "/v1/batches/$id" "$CLARA" >/dev/null 2>&1 || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "$wanted" ] && return 0
    sleep 0.5
  done
  cat "$BODY" >&2 || true
  tail -80 "$LOG" >&2 || true
  fail "batch $id never became $wanted (got $state)"
}
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=100" |
    jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
}
submit_batch() {
  local token="$1" contract="$2" pdu="$3" readings="$4" data code
  data="$(jq -nc --arg p "$pdu" --arg r "$readings" '{pduId:$p,readings:$r}')"
  code="$(post "/v1/contracts/$contract/batches" "$token" "$data")"
  [ "$code" = "201" ] || fail "submitBatch on $contract answered $code: $(cat "$BODY")"
  BATCH="$(J .batchId)"
}
cleanup() {
  if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
  arcod_run run --down --impl . >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null || true
}
trap cleanup EXIT
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2; exit 1' ERR

say "stop the previous stack and start from a clean build"
cleanup
rm -rf .arcod

say "check and build"
arcod_run check . >/dev/null
arcod_run build --impl . >/dev/null

say "utility meter mock on :$MOCK_PORT"
node mocks/meter.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "utility meter mock"

say "run (Api 8098, Metering 8099, Settlement 8100)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$METERING_PORT/v1/ping" "metering (go)"
wait_health "http://localhost:$SETTLEMENT_PORT/v1/ping" "settlement (python)"

ANN="$(token ann)"
BEN="$(token ben)"
CLARA="$(token clara)"
OPS="$(token ops)"
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$CLARA" ] && [ -n "$OPS" ] || fail "keycloak tokens"

say "auth, customers, halls and contracts"
[ "$(post /v1/contracts none '{}')" = "401" ] || fail "anonymous createContract must be 401"
[ "$(post /v1/contracts "$CLARA" '{"code":"DC-X-1","hallId":"x","racks":1,"contractedKw":1}')" = "403" ] || fail "ops createContract must be 403"
[ "$(post /v1/customers "$ANN" '{"name":"Ann Compute"}')" = "201" ] || fail "register ann customer"
[ "$(post /v1/customers "$ANN" '{"name":"Ann Compute"}')" = "409" ] || fail "second customer must be 409"
[ "$(post /v1/customers "$BEN" '{"name":"Ben Storage"}')" = "201" ] || fail "register ben customer"
[ "$(post /v1/halls "$CLARA" '{"name":"Oslo North","region":"eu-north","capacityKw":1000}')" = "201" ] || fail "register hall 1"
H1="$(J .id)"
[ "$(post /v1/halls "$CLARA" '{"name":"Frankfurt West","region":"eu-west","capacityKw":800}')" = "201" ] || fail "register hall 2"
H2="$(J .id)"
[ "$(post /v1/contracts "$ANN" '{"code":"DC-BAD-1","hallId":"missing","racks":1,"contractedKw":5}')" = "404" ] || fail "unknown hall must be 404"
[ "$(post /v1/contracts "$ANN" '{"code":"DC-BAD-2","hallId":"'"$H1"'","racks":1,"contractedKw":0}')" = "400" ] || fail "zero power must be 400"

create_contract() {
  local token="$1" code="$2" hall="$3" racks="$4" kw="$5" data code_http
  data="$(jq -nc --arg c "$code" --arg h "$hall" --argjson r "$racks" --argjson k "$kw" '{code:$c,hallId:$h,racks:$r,contractedKw:$k}')"
  code_http="$(post /v1/contracts "$token" "$data")"
  [ "$code_http" = "201" ] || fail "createContract $code answered $code_http: $(cat "$BODY")"
  CONTRACT="$(J .id)"
}
create_contract "$ANN" "DC-ALPHA-01" "$H1" 4 10
C1="$CONTRACT"
create_contract "$BEN" "DC-BRAVO-02" "$H2" 8 20
C2="$CONTRACT"
create_contract "$ANN" "DC-CHARLIE-03" "$H1" 1 5
C3="$CONTRACT"
[ "$(post /v1/contracts "$ANN" '{"code":"DC-ALPHA-01","hallId":"'"$H1"'","racks":1,"contractedKw":1}')" = "409" ] || fail "duplicate contract code must be 409"
[ "$(get /v1/contracts "$CLARA")" = "200" ] || fail "contract list"
[ "$(J 'length')" = "3" ] || fail "expected 3 contracts, got $(J 'length')"
[ "$(get /v1/contracts "$ANN")" = "403" ] || fail "customer contract list must be 403"

say "PDU batches: minor, major, critical"
S1_READINGS='{"watts":9500,"minutes":240}
{"watts":10500,"minutes":30}
{"watts":9000,"minutes":120}'
S2_READINGS='{"watts":9500,"minutes":120}
{"watts":11200,"minutes":60}'
S3_READINGS='{"watts":19000,"minutes":240}
{"watts":26000,"minutes":180}'

data="$(jq -nc --arg p "PDU-A1" --arg r "$S1_READINGS" '{pduId:$p,readings:$r}')"
[ "$(post "/v1/contracts/$C1/batches" "$BEN" "$data")" = "403" ] || fail "foreign customer submitBatch must be 403"
[ "$(post "/v1/contracts/$C1/batches" "$ANN" '{"pduId":"PDU-A1","readings":"not-json"}')" = "400" ] || fail "invalid NDJSON must be 400"

submit_batch "$ANN" "$C1" "PDU-A1" "$S1_READINGS"
B1="$BATCH"
submit_batch "$ANN" "$C1" "PDU-A2" "$S2_READINGS"
B2="$BATCH"
submit_batch "$BEN" "$C2" "PDU-B1" "$S3_READINGS"
B3="$BATCH"

wait_batch "$B1" assessed
[ "$(J .peakWatts)" = "10500" ] && [ "$(J .energyWh)" = "61250" ] && [ "$(J .overageWh)" = "250" ] && [ "$(J .overLimitMinutes)" = "30" ] || fail "B1 summary: $(cat "$BODY")"
[ "$(J .severity)" = "minor" ] && [ "$(J .chargeCents)" = "5" ] || fail "B1 assessment: $(cat "$BODY")"

wait_batch "$B2" assessed
[ "$(J .peakWatts)" = "11200" ] && [ "$(J .energyWh)" = "30200" ] && [ "$(J .overageWh)" = "1200" ] && [ "$(J .overLimitMinutes)" = "60" ] || fail "B2 summary: $(cat "$BODY")"
[ "$(J .severity)" = "major" ] && [ "$(J .chargeCents)" = "22" ] || fail "B2 assessment: $(cat "$BODY")"

wait_batch "$B3" assessed
[ "$(J .peakWatts)" = "26000" ] && [ "$(J .energyWh)" = "154000" ] && [ "$(J .overageWh)" = "18000" ] && [ "$(J .overLimitMinutes)" = "180" ] || fail "B3 summary: $(cat "$BODY")"
[ "$(J .severity)" = "critical" ] && [ "$(J .chargeCents)" = "412" ] || fail "B3 assessment: $(cat "$BODY")"

say "contract totals, CSV and mail"
get "/v1/contracts/$C1" "$ANN" >/dev/null
[ "$(J .state)" = "over_budget" ] && [ "$(J .severity)" = "major" ] && [ "$(J .peakWatts)" = "11200" ] || fail "C1 state: $(cat "$BODY")"
[ "$(J .totalEnergyWh)" = "91450" ] && [ "$(J .totalOverageWh)" = "1450" ] && [ "$(J .totalChargeCents)" = "27" ] && [ "$(J .batches)" = "2" ] || fail "C1 totals: $(cat "$BODY")"
get "/v1/contracts/$C2" "$BEN" >/dev/null
[ "$(J .state)" = "over_budget" ] && [ "$(J .severity)" = "critical" ] && [ "$(J .totalChargeCents)" = "412" ] || fail "C2 state: $(cat "$BODY")"
get "/v1/contracts/$C3" "$ANN" >/dev/null
[ "$(J .state)" = "active" ] && [ "$(J .batches)" = "0" ] || fail "C3 state: $(cat "$BODY")"
get "/v1/contracts/$C1" "$BEN" >/dev/null || true
[ "$(get "/v1/contracts/$C1" "$BEN")" = "403" ] || fail "foreign customer contract read must be 403"

[ "$(get "/v1/batches/$B1/assessment.csv" "$ANN")" = "200" ] || fail "batch CSV download"
grep -q "$B1" "$BODY" || fail "CSV does not name the batch"
grep -q "minor" "$BODY" || fail "CSV does not carry severity"
grep -q ",5,18" "$BODY" || fail "CSV does not carry charge/tariff"
[ "$(get "/v1/batches/$B1/assessment.csv" "$BEN")" = "403" ] || fail "foreign customer CSV must be 403"
[ "$(mail_count "Power overage alert")" = "3" ] || fail "expected 3 alert mails, got $(mail_count "Power overage alert")"

say "external tariff service was called by the Python job"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .calls)" = "3" ] || fail "UtilityMeter calls: $(cat "$BODY")"
[ "$(J '.byRegion["eu-north"]')" = "2" ] && [ "$(J '.byRegion["eu-west"]')" = "1" ] || fail "UtilityMeter regions: $(cat "$BODY")"

say "invoices"
[ "$(post "/v1/contracts/$C3/invoice" "$CLARA" '{"period":"2026-12"}')" = "409" ] || fail "invoice without assessments must be 409"
[ "$(post "/v1/contracts/$C1/invoice" "$ANN" '{"period":"2026-12"}')" = "403" ] || fail "customer invoice must be 403"
[ "$(post "/v1/contracts/$C1/invoice" "$CLARA" '{"period":"2026-12"}')" = "201" ] || fail "invoice C1"
INV1="$(J .id)"
[ "$(J .chargeCents)" = "27" ] && [ "$(J .batches)" = "2" ] && [ "$(J .energyWh)" = "91450" ] && [ "$(J .overageWh)" = "1450" ] || fail "invoice C1 body: $(cat "$BODY")"
[ "$(post "/v1/contracts/$C1/invoice" "$CLARA" '{"period":"2026-12"}')" = "409" ] || fail "second invoice must be 409"
[ "$(post "/v1/contracts/$C2/invoice" "$CLARA" '{"period":"2026-12"}')" = "201" ] || fail "invoice C2"
INV2="$(J .id)"
[ "$(J .chargeCents)" = "412" ] && [ "$(J .batches)" = "1" ] || fail "invoice C2 body: $(cat "$BODY")"
get "/v1/invoices/$INV1" "$ANN" >/dev/null; [ "$(J .id)" = "$INV1" ] || fail "customer invoice read"
[ "$(get "/v1/invoices/$INV1" "$BEN")" = "403" ] || fail "foreign customer invoice read must be 403"
[ "$(get "/v1/invoices/$INV1/file" "$ANN")" = "200" ] || fail "invoice CSV download"
grep -q "2026-12,2,91450,1450,27" "$BODY" || fail "invoice CSV: $(cat "$BODY")"
[ "$(mail_count "Colocation invoice")" = "2" ] || fail "expected 2 invoice mails, got $(mail_count "Colocation invoice")"
get "/v1/contracts/$C1" "$ANN" >/dev/null; [ "$(J .state)" = "invoiced" ] || fail "C1 not invoiced"
data="$(jq -nc --arg p "PDU-A9" --arg r '{"watts":5000,"minutes":10}' '{pduId:$p,readings:$r}')"
[ "$(post "/v1/contracts/$C1/batches" "$ANN" "$data")" = "409" ] || fail "batch on invoiced contract must be 409"

say "board and OLAP"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "customer board must be 403"
[ "$(get /v1/board "$CLARA")" = "403" ] || fail "ops board must be 403"
[ "$(get /v1/board "$OPS")" = "200" ] || fail "board"
[ "$(J .customers)" = "2" ] && [ "$(J .halls)" = "2" ] && [ "$(J .contracts)" = "3" ] && [ "$(J .batches)" = "3" ] && [ "$(J .assessments)" = "3" ] && [ "$(J .invoices)" = "2" ] && [ "$(J .overageWh)" = "19450" ] && [ "$(J .chargeCents)" = "439" ] && [ "$(J .critical)" = "1" ] && [ "$(J .major)" = "1" ] && [ "$(J .minor)" = "1" ] && [ "$(J .metrics)" = "3" ] || fail "board: $(cat "$BODY")"

printf '\nPASS: 097-colocation-guard (2 halls, 3 contracts, 3 batches, 19450 overage Wh, 439 cents, 3 metrics, 2 invoices)\n'
