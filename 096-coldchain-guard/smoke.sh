#!/usr/bin/env bash
# 096-coldchain-guard: pharmaceutical cold-chain excursion management.
# Node Api door and SQL writer, Go Ingest consumer on S3 NDJSON, Python
# Assessor consumer writing CSV and ClickHouse ColdMetric. Six external
# systems: PostgreSQL, Redis (cache + queue), MinIO/S3, Keycloak, Mailpit,
# ClickHouse. Three languages, three consumers.
#
# Scenario: two logistics sites, three shipments; a minor 10-minute warm
# excursion (100 units -> 10 lost), a major 45-minute one (40 -> 20) and a
# critical 130-minute one (60 -> 60). Quality cannot release the critical lot,
# releases S1, destroys S2 and S3; mail, CSV, OLAP metrics and board are checked.
set -euo pipefail
cd "$(dirname "$0")"

PORT=8095
INGEST_PORT=8096
ASSESSOR_PORT=8097
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-096-body.json
LOG=/tmp/arcod-096.log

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
  fail "batch $id never became $wanted (got $state)"
}
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=100" |
    jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
}
submit_batch() {
  local shipment="$1" sensor="$2" readings="$3" data code
  data="$(jq -nc --arg s "$sensor" --arg r "$readings" '{sensorId:$s,readings:$r}')"
  code="$(post "/v1/shipments/$shipment/batches" "$ANN" "$data")"
  [ "$code" = "201" ] || fail "submitBatch on $shipment answered $code: $(cat "$BODY")"
  BATCH="$(J .batchId)"
}
cleanup() {
  if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
  arcod_run run --down --impl . >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2; exit 1' ERR

say "stop the previous stack"
cleanup

say "check and build"
arcod_run check . >/dev/null
arcod_run build --impl . >/dev/null

say "run (Api 8095, Ingest 8096, Assessor 8097)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$INGEST_PORT/v1/ping" "ingest (go)"
wait_health "http://localhost:$ASSESSOR_PORT/v1/ping" "assessor (python)"

ANN="$(token ann)"
BEN="$(token ben)"
CLARA="$(token clara)"
OPS="$(token ops)"
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$CLARA" ] && [ -n "$OPS" ] || fail "keycloak tokens"

say "auth, sites and shipments"
[ "$(post /v1/shipments none '{}')" = "401" ] || fail "anonymous createShipment must be 401"
[ "$(post /v1/shipments "$CLARA" '{"lotCode":"CC-X-1","product":"X","minTempX10":20,"maxTempX10":80,"units":10}')" = "403" ] || fail "quality createShipment must be 403"
[ "$(post /v1/sites "$ANN" '{"name":"Oslo Cold Hub"}')" = "201" ] || fail "register ann site"
[ "$(post /v1/sites "$ANN" '{"name":"Oslo Cold Hub"}')" = "409" ] || fail "second site must be 409"
[ "$(post /v1/sites "$BEN" '{"name":"Bergen Pharma"}')" = "201" ] || fail "register ben site"
[ "$(post /v1/shipments "$ANN" '{"lotCode":"CC-BAD-1","product":"Vaccine","minTempX10":80,"maxTempX10":20,"units":10}')" = "400" ] || fail "inverted window must be 400"

create_shipment() {
  local token="$1" lot="$2" product="$3" min="$4" max="$5" units="$6" data code
  data="$(jq -nc --arg l "$lot" --arg p "$product" --argjson a "$min" --argjson b "$max" --argjson u "$units" '{lotCode:$l,product:$p,minTempX10:$a,maxTempX10:$b,units:$u}')"
  code="$(post /v1/shipments "$token" "$data")"
  [ "$code" = "201" ] || fail "createShipment $lot answered $code: $(cat "$BODY")"
  SHIP="$(J .id)"
}
create_shipment "$ANN" "CC-ALPHA-01" "Vaccine Alpha" 20 80 100
S1="$SHIP"
create_shipment "$ANN" "CC-BRAVO-02" "Biologic Bravo" 20 80 40
S2="$SHIP"
create_shipment "$ANN" "CC-CHARLIE-03" "Insulin Charlie" 20 80 60
S3="$SHIP"
[ "$(get /v1/shipments "$CLARA")" = "200" ] || fail "shipment list"
[ "$(J 'length')" = "3" ] || fail "expected 3 shipments, got $(J 'length')"
[ "$(get /v1/shipments "$ANN")" = "403" ] || fail "logistics shipment list must be 403"

say "batches: minor, major, critical"
S1_READINGS='{"tempX10":50,"minutes":10}
{"tempX10":75,"minutes":10}
{"tempX10":85,"minutes":10}
{"tempX10":60,"minutes":5}'
S2_READINGS='{"tempX10":50,"minutes":20}
{"tempX10":110,"minutes":45}
{"tempX10":60,"minutes":10}'
S3_READINGS='{"tempX10":60,"minutes":20}
{"tempX10":140,"minutes":130}'

data="$(jq -nc --arg s "SENSOR-A1" --arg r "$S1_READINGS" '{sensorId:$s,readings:$r}')"
[ "$(post "/v1/shipments/$S1/batches" "$BEN" "$data")" = "403" ] || fail "foreign site submitBatch must be 403"
[ "$(post "/v1/shipments/$S1/batches" "$ANN" '{"sensorId":"SENSOR-A1","readings":"not-json"}')" = "400" ] || fail "invalid NDJSON must be 400"

submit_batch "$S1" "SENSOR-A1" "$S1_READINGS"
B1="$BATCH"
[ "$(J .readings)" = "4" ] || fail "batch 1 readings"
submit_batch "$S2" "SENSOR-B2" "$S2_READINGS"
B2="$BATCH"
submit_batch "$S3" "SENSOR-C3" "$S3_READINGS"
B3="$BATCH"

wait_batch "$B1" assessed
[ "$(J .minTempX10)" = "50" ] && [ "$(J .maxTempX10)" = "85" ] && [ "$(J .excursionMinutes)" = "10" ] || fail "B1 summary: $(cat "$BODY")"
[ "$(J .lostUnits)" = "10" ] && [ "$(J .severity)" = "minor" ] || fail "B1 assessment: $(cat "$BODY")"

wait_batch "$B2" assessed
[ "$(J .minTempX10)" = "50" ] && [ "$(J .maxTempX10)" = "110" ] && [ "$(J .excursionMinutes)" = "45" ] || fail "B2 summary: $(cat "$BODY")"
[ "$(J .lostUnits)" = "20" ] && [ "$(J .severity)" = "major" ] || fail "B2 assessment: $(cat "$BODY")"

wait_batch "$B3" assessed
[ "$(J .minTempX10)" = "60" ] && [ "$(J .maxTempX10)" = "140" ] && [ "$(J .excursionMinutes)" = "130" ] || fail "B3 summary: $(cat "$BODY")"
[ "$(J .lostUnits)" = "60" ] && [ "$(J .severity)" = "critical" ] || fail "B3 assessment: $(cat "$BODY")"

say "shipment state, CSV and mail"
get "/v1/shipments/$S1" "$CLARA" >/dev/null
[ "$(J .state)" = "quarantined" ] && [ "$(J .severity)" = "minor" ] && [ "$(J .lostUnits)" = "10" ] || fail "S1 state: $(cat "$BODY")"
get "/v1/shipments/$S2" "$CLARA" >/dev/null
[ "$(J .state)" = "quarantined" ] && [ "$(J .severity)" = "major" ] && [ "$(J .lostUnits)" = "20" ] || fail "S2 state: $(cat "$BODY")"
get "/v1/shipments/$S3" "$CLARA" >/dev/null
[ "$(J .state)" = "quarantined" ] && [ "$(J .severity)" = "critical" ] && [ "$(J .lostUnits)" = "60" ] || fail "S3 state: $(cat "$BODY")"

[ "$(get "/v1/batches/$B1/assessment.csv" "$CLARA")" = "200" ] || fail "batch CSV download"
grep -q "$B1" "$BODY" || fail "CSV does not name the batch"
grep -q "minor" "$BODY" || fail "CSV does not carry severity"
[ "$(get "/v1/batches/$B1/assessment.csv" "$ANN")" = "403" ] || fail "logistics CSV must be 403"
[ "$(mail_count "Cold-chain alert")" = "3" ] || fail "expected 3 alert mails, got $(mail_count "Cold-chain alert")"

say "dispositions"
[ "$(post "/v1/shipments/$S3/disposition" "$CLARA" '{"decision":"release","note":"try"}')" = "400" ] || fail "critical release must be 400"
[ "$(post "/v1/shipments/$S1/disposition" "$BEN" '{"decision":"release","note":"own"}')" = "403" ] || fail "logistics resolve must be 403"
[ "$(post "/v1/shipments/$S1/disposition" "$CLARA" '{"decision":"release","note":"minor, safe"}')" = "200" ] || fail "release S1"
[ "$(post "/v1/shipments/$S1/disposition" "$CLARA" '{"decision":"release","note":"again"}')" = "409" ] || fail "second disposition must be 409"
[ "$(post "/v1/shipments/$S2/disposition" "$CLARA" '{"decision":"destroy","note":"major excursion"}')" = "200" ] || fail "destroy S2"
[ "$(post "/v1/shipments/$S3/disposition" "$OPS" '{"decision":"destroy","note":"critical"}')" = "200" ] || fail "destroy S3"
get "/v1/shipments/$S1" "$CLARA" >/dev/null; [ "$(J .state)" = "released" ] || fail "S1 not released"
get "/v1/shipments/$S2" "$CLARA" >/dev/null; [ "$(J .state)" = "destroyed" ] || fail "S2 not destroyed"
get "/v1/shipments/$S3" "$CLARA" >/dev/null; [ "$(J .state)" = "destroyed" ] || fail "S3 not destroyed"
[ "$(mail_count "Disposition:")" = "3" ] || fail "expected 3 disposition mails, got $(mail_count "Disposition:")"

say "board and OLAP"
[ "$(get /v1/board "$CLARA")" = "403" ] || fail "quality board must be 403"
[ "$(get /v1/board "$OPS")" = "200" ] || fail "board"
[ "$(J .sites)" = "2" ] && [ "$(J .shipments)" = "3" ] && [ "$(J .batches)" = "3" ] && [ "$(J .excursions)" = "3" ] && [ "$(J .dispositions)" = "3" ] && [ "$(J .lostUnits)" = "90" ] && [ "$(J .critical)" = "1" ] && [ "$(J .major)" = "1" ] && [ "$(J .minor)" = "1" ] && [ "$(J .metrics)" = "3" ] || fail "board: $(cat "$BODY")"

printf '\nPASS: 096-coldchain-guard (2 sites, 3 shipments, 3 batches, 90 lost units, 3 metrics, 3 dispositions)\n'
