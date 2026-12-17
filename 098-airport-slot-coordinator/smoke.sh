#!/usr/bin/env bash
# 098-airport-slot-coordinator: airlines request seasonal slots, Go Capacity
# claims hourly runway units with curfew checks, Python Clearing confirms with
# the external SlotATC service and writes fees/CSV/ClickHouse metrics, Node
# records allocations and mails decisions.
# Seven systems: Postgres, Redis (cache + queue), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the SlotATC mock. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8091
CAPACITY_PORT=8092
CLEARING_PORT=8093
MOCK_PORT=9094
BASE="http://localhost:$PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-098-body.json
LOG=/tmp/arcod-098.log
MOCKLOG=/tmp/arcod-098-mock.log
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
wait_request() {
  local id="$1" want="$2" state=""
  for _ in $(seq 1 120); do
    get "/v1/requests/$id" "$CLARA" >/dev/null
    state="$(J .state)"
    [ "$state" = "$want" ] && return 0
    sleep 1
  done
  fail "request $id stayed $state, wanted $want"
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
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2; exit 1' ERR

say "stop the previous stack and start from a clean build"
cleanup
rm -rf .arcod

say "check and build"
arcod_run check . >/dev/null
arcod_run build --impl . >/dev/null

say "slot ATC mock on :$MOCK_PORT"
node mocks/atc.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "slot ATC mock"

say "run (Api 8091, Capacity 8092, Clearing 8093)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$CAPACITY_PORT/v1/ping" "capacity (go)"
wait_health "http://localhost:$CLEARING_PORT/v1/ping" "clearing (python)"

ANN="$(token ann)"
BEN="$(token ben)"
CLARA="$(token clara)"
OPS="$(token ops)"
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$CLARA" ] && [ -n "$OPS" ] || fail "keycloak tokens"

say "auth, airlines, airports and seasons"
[ "$(post /v1/airlines none '{}')" = "401" ] || fail "anonymous registerAirline must be 401"
[ "$(post /v1/airlines "$CLARA" '{"name":"Coord","code":"CO","historySlots":0}')" = "403" ] || fail "coordinator registerAirline must be 403"
[ "$(post /v1/airlines "$ANN" '{"name":"Ann Air","code":"SU","historySlots":4}')" = "201" ] || fail "register ann airline"
[ "$(post /v1/airlines "$ANN" '{"name":"Ann Air","code":"SU","historySlots":4}')" = "409" ] || fail "second airline must be 409"
[ "$(post /v1/airlines "$BEN" '{"name":"Ben Blue","code":"DP","historySlots":0}')" = "201" ] || fail "register ben airline"
[ "$(post /v1/airlines "$BEN" '{"name":"Dup Code","code":"SU","historySlots":1}')" = "409" ] || fail "duplicate airline code must be 409"
[ "$(get /v1/airline "$ANN")" = "200" ] && [ "$(J .code)" = "SU" ] && [ "$(J .historySlots)" = "4" ] || fail "ann airline profile: $(cat "$BODY")"
[ "$(post /v1/airports "$ANN" '{"name":"Sheremetyevo","code":"SVO","capacityPerHour":2,"curfewStart":23,"curfewEnd":6}')" = "403" ] || fail "airline registerAirport must be 403"
[ "$(post /v1/airports "$CLARA" '{"name":"Sheremetyevo","code":"SVO","capacityPerHour":2,"curfewStart":23,"curfewEnd":6}')" = "201" ] || fail "register SVO"
A1="$(J .id)"
[ "$(post /v1/airports "$CLARA" '{"name":"Pulkovo","code":"LED","capacityPerHour":1,"curfewStart":23,"curfewEnd":6}')" = "201" ] || fail "register LED"
A2="$(J .id)"
[ "$(post /v1/airports "$CLARA" '{"name":"Duplicate","code":"SVO","capacityPerHour":1,"curfewStart":23,"curfewEnd":6}')" = "409" ] || fail "duplicate airport code must be 409"
[ "$(post /v1/airports "$CLARA" '{"name":"Bad Curfew","code":"XXX","capacityPerHour":1,"curfewStart":5,"curfewEnd":5}')" = "400" ] || fail "zero-length curfew must be 400"
[ "$(get /v1/airports "$ANN")" = "200" ] && [ "$(J 'length')" = "2" ] || fail "airport list: $(cat "$BODY")"
data="$(jq -nc --arg a "$A1" '{airportId:$a,code:"S26",startDate:"2026-03-29",endDate:"2026-10-24"}')"
[ "$(post /v1/seasons "$ANN" "$data")" = "403" ] || fail "airline createSeason must be 403"
[ "$(post /v1/seasons "$CLARA" '{"airportId":"missing","code":"S26","startDate":"2026-03-29","endDate":"2026-10-24"}')" = "404" ] || fail "unknown airport must be 404"
data="$(jq -nc --arg a "$A1" '{airportId:$a,code:"S26",startDate:"2026-03-29",endDate:"2026-10-24"}')"
[ "$(post /v1/seasons "$CLARA" "$data")" = "201" ] || fail "create season S26"
S1="$(J .id)"
[ "$(J .capacityPerHour)" = "2" ] && [ "$(J .curfewStart)" = "23" ] && [ "$(J .curfewEnd)" = "6" ] && [ "$(J .state)" = "open" ] || fail "season S26 body: $(cat "$BODY")"
[ "$(post /v1/seasons "$CLARA" "$data")" = "409" ] || fail "duplicate season must be 409"
data="$(jq -nc --arg a "$A2" '{airportId:$a,code:"W26",startDate:"2026-10-25",endDate:"2027-03-27"}')"
[ "$(post /v1/seasons "$CLARA" "$data")" = "201" ] || fail "create season W26"
S2="$(J .id)"
[ "$(get /v1/seasons "$ANN")" = "200" ] && [ "$(J 'length')" = "2" ] || fail "season list: $(cat "$BODY")"
[ "$(get "/v1/seasons/$S1" "$ANN")" = "200" ] || fail "season read"

say "slot requests: capacity, curfew, partial, waitlist"
[ "$(post "/v1/seasons/$S1/requests" "$CLARA" '{"flightNumber":"SU101","hour":8,"requestedSlots":2}')" = "403" ] || fail "coordinator submitRequest must be 403"
[ "$(post "/v1/seasons/$S1/requests" "$ANN" '{"flightNumber":"bad","hour":8,"requestedSlots":1}')" = "400" ] || fail "bad flight number must be 400"
[ "$(post "/v1/seasons/$S1/requests" "$ANN" '{"flightNumber":"SU100","hour":24,"requestedSlots":1}')" = "400" ] || fail "hour 24 must be 400"
[ "$(post "/v1/seasons/$S1/requests" "$ANN" '{"flightNumber":"SU100","hour":8,"requestedSlots":5}')" = "400" ] || fail "five slots must be 400"
[ "$(post "/v1/seasons/missing/requests" "$ANN" '{"flightNumber":"SU100","hour":8,"requestedSlots":1}')" = "404" ] || fail "unknown season must be 404"

submit_request() {
  local token="$1" season="$2" flight="$3" hour="$4" slots="$5" data http
  data="$(jq -nc --arg f "$flight" --argjson h "$hour" --argjson s "$slots" '{flightNumber:$f,hour:$h,requestedSlots:$s}')"
  http="$(post "/v1/seasons/$season/requests" "$token" "$data")"
  [ "$http" = "201" ] || fail "submitRequest $flight answered $http: $(cat "$BODY")"
  REQUEST="$(J .requestId)"
}
submit_request "$ANN" "$S1" "SU101" 8 2
R1="$REQUEST"
[ "$(post "/v1/seasons/$S1/requests" "$ANN" '{"flightNumber":"SU101","hour":9,"requestedSlots":1}')" = "409" ] || fail "duplicate flight request must be 409"
submit_request "$BEN" "$S1" "DP202" 8 1
R2="$REQUEST"
submit_request "$BEN" "$S1" "DP203" 9 1
R3="$REQUEST"
submit_request "$ANN" "$S1" "SU303" 23 1
R4="$REQUEST"
submit_request "$BEN" "$S1" "DP404" 10 2
R5="$REQUEST"
submit_request "$ANN" "$S1" "SU505" 11 3
R6="$REQUEST"

wait_request "$R1" allocated
[ "$(J .grantedSlots)" = "2" ] && [ "$(J .requestedSlots)" = "2" ] && [ "$(J .runway)" = "09L" ] && [ "$(J .slotCode)" = "S26-SVO-08-2" ] && [ "$(J .chargeCents)" = "240" ] && [ "$(J .priority)" = "grandfather" ] && [ "$(J .reason)" = "ok" ] || fail "R1: $(cat "$BODY")"

wait_request "$R2" waitlisted
[ "$(J .grantedSlots)" = "0" ] && [ "$(J .runway)" = "" ] && [ "$(J .slotCode)" = "" ] && [ "$(J .chargeCents)" = "0" ] && [ "$(J .priority)" = "new" ] && [ "$(J .reason)" = "capacity" ] || fail "R2: $(cat "$BODY")"

wait_request "$R3" allocated
[ "$(J .grantedSlots)" = "1" ] && [ "$(J .runway)" = "27R" ] && [ "$(J .slotCode)" = "S26-SVO-09-1" ] && [ "$(J .chargeCents)" = "120" ] && [ "$(J .priority)" = "new" ] || fail "R3: $(cat "$BODY")"

wait_request "$R4" rejected
[ "$(J .grantedSlots)" = "0" ] && [ "$(J .reason)" = "curfew" ] && [ "$(J .runway)" = "" ] && [ "$(J .chargeCents)" = "0" ] && [ "$(J .priority)" = "grandfather" ] || fail "R4: $(cat "$BODY")"

wait_request "$R5" allocated
[ "$(J .grantedSlots)" = "2" ] && [ "$(J .runway)" = "09L" ] && [ "$(J .slotCode)" = "S26-SVO-10-2" ] && [ "$(J .chargeCents)" = "240" ] || fail "R5: $(cat "$BODY")"

wait_request "$R6" partial
[ "$(J .requestedSlots)" = "3" ] && [ "$(J .grantedSlots)" = "2" ] && [ "$(J .runway)" = "27R" ] && [ "$(J .slotCode)" = "S26-SVO-11-2" ] && [ "$(J .chargeCents)" = "240" ] && [ "$(J .priority)" = "grandfather" ] && [ "$(J .reason)" = "partial_capacity" ] || fail "R6: $(cat "$BODY")"

say "request read access, allocation CSV and mail"
[ "$(get "/v1/requests/$R1" "$ANN")" = "200" ] && [ "$(J .state)" = "allocated" ] || fail "owner request read"
[ "$(get "/v1/requests/$R1" "$BEN")" = "403" ] || fail "foreign airline request read must be 403"
[ "$(get "/v1/requests/$R1" "$CLARA")" = "200" ] || fail "coordinator request read"
[ "$(get "/v1/requests/$R1/allocation.csv" "$ANN")" = "200" ] || fail "allocation CSV download"
grep -q "$R1" "$BODY" || fail "allocation CSV does not name the request"
grep -q "S26-SVO-08-2" "$BODY" || fail "allocation CSV does not carry slot code"
grep -q ",240,120" "$BODY" || fail "allocation CSV does not carry charge/score: $(cat "$BODY")"
[ "$(get "/v1/requests/$R1/allocation.csv" "$BEN")" = "403" ] || fail "foreign airline CSV must be 403"
[ "$(mail_count "Slot decision")" = "6" ] || fail "expected 6 decision mails, got $(mail_count "Slot decision")"

say "external SlotATC called only for accepted/partial requests"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .calls)" = "4" ] || fail "SlotATC calls: $(cat "$BODY")"
[ "$(J '.byAirport["SVO"]')" = "4" ] || fail "SlotATC byAirport: $(cat "$BODY")"
[ "$(J .totalSlots)" = "7" ] || fail "SlotATC totalSlots: $(cat "$BODY")"

say "season counters and publish schedule"
get "/v1/seasons/$S1" "$CLARA" >/dev/null
[ "$(J .requests)" = "6" ] && [ "$(J .grantedSlots)" = "7" ] && [ "$(J .waitlisted)" = "1" ] && [ "$(J .rejected)" = "1" ] && [ "$(J .state)" = "open" ] || fail "season counters: $(cat "$BODY")"
[ "$(post "/v1/seasons/$S1/publish" "$ANN" '{}')" = "403" ] || fail "airline publishSeason must be 403"
[ "$(post "/v1/seasons/$S1/publish" "$CLARA" '{}')" = "201" ] || fail "publish season"
[ "$(J .state)" = "published" ] || fail "published season state: $(cat "$BODY")"
[ "$(post "/v1/seasons/$S1/publish" "$CLARA" '{}')" = "409" ] || fail "second publish must be 409"
[ "$(get "/v1/seasons/$S1/schedule.csv" "$ANN")" = "200" ] || fail "schedule CSV download"
grep -q "seasonId,airportCode,airlineCode,flightNumber" "$BODY" || fail "schedule CSV header"
grep -q "SU101" "$BODY" && grep -q "DP203" "$BODY" && grep -q "SU505" "$BODY" || fail "schedule CSV rows: $(cat "$BODY")"
if grep -q "DP202" "$BODY"; then fail "waitlisted request leaked into schedule CSV"; fi
[ "$(wc -l < "$BODY" | tr -d ' ')" = "5" ] || fail "schedule CSV lines: $(wc -l < "$BODY")"
[ "$(post "/v1/seasons/$S1/requests" "$ANN" '{"flightNumber":"SU999","hour":12,"requestedSlots":1}')" = "409" ] || fail "request on published season must be 409"

say "board and OLAP"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "airline board must be 403"
[ "$(get /v1/board "$CLARA")" = "403" ] || fail "coordinator board must be 403"
[ "$(get /v1/board "$OPS")" = "200" ] || fail "board"
[ "$(J .airlines)" = "2" ] && [ "$(J .airports)" = "2" ] && [ "$(J .seasons)" = "2" ] && [ "$(J .requests)" = "6" ] && [ "$(J .allocations)" = "6" ] && [ "$(J .allocated)" = "3" ] && [ "$(J .partial)" = "1" ] && [ "$(J .waitlisted)" = "1" ] && [ "$(J .rejected)" = "1" ] && [ "$(J .grantedSlots)" = "7" ] && [ "$(J .chargeCents)" = "840" ] && [ "$(J .metrics)" = "6" ] || fail "board: $(cat "$BODY")"

printf "\nPASS: 098-airport-slot-coordinator (2 airlines, 2 airports, 2 seasons, 6 requests, 7 granted slots, 840 cents, 6 metrics, 4 ATC calls)\n"
