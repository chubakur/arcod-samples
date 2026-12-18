#!/usr/bin/env bash
# 101-geofence-pricing: admin defines service zones as polygons (MySQL 8
# geometry, ST_Contains/ST_Intersects), dispatchers place orders with WKT
# pickup/dropoff points. Node Api resolves zones and snapshots to S3; Go Planner
# re-checks the polygons, weight and distance limits and claims in Redis KV;
# Python Pricer asks the external RouteDesk for fuel/toll, computes the tariff,
# writes the invoice CSV and OrderMetric in ClickHouse; a Node job records the
# Invoice row and mails the customer. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8113
PLANNER_PORT=8114
PRICER_PORT=8115
MOCK_PORT=9097
BASE="http://localhost:$PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-101-body.json
LOG=/tmp/arcod-101.log
MOCKLOG=/tmp/arcod-101-mock.log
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
wait_order() {
  local id="$1" want="$2" state=""
  for _ in $(seq 1 120); do
    get "/v1/orders/$id" "$ANN" >/dev/null
    state="$(J .state)"
    if [ "$state" = "$want" ]; then return 0; fi
    if [ "$state" != "pending" ]; then fail "order $id became $state, wanted $want: $(cat "$BODY")"; fi
    sleep 1
  done
  fail "order $id stayed pending, wanted $want"
}
wait_zone() {
  local code="$1" expr="$2" value=""
  for _ in $(seq 1 60); do
    get "/v1/zones/$code" "$ANN" >/dev/null
    value="$(J "$expr")"
    [ "$value" = "$3" ] && return 0
    sleep 0.5
  done
  fail "zone $code $expr is $value, wanted $3: $(cat "$BODY")"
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

say "route desk mock on :$MOCK_PORT"
node mocks/route-desk.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "route desk mock"

say "run (Api 8113, Planner 8114, Pricer 8115)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$PLANNER_PORT/v1/ping" "planner (go)"
wait_health "http://localhost:$PRICER_PORT/v1/ping" "pricer (python)"

ANN="$(token ann)"
DAN="$(token dan)"
BEN="$(token ben)"
[ -n "$ANN" ] && [ -n "$DAN" ] && [ -n "$BEN" ] || fail "keycloak tokens"

say "auth and zones"
[ "$(get /v1/zones none)" = "401" ] || fail "anonymous zones must be 401"
[ "$(post /v1/zones none '{}')" = "401" ] || fail "anonymous registerZone must be 401"
reg_zone() {
  local code="$1" name="$2" boundary="$3" base="$4" perkm="$5" surge="$6" tax="$7" maxkm="$8" data http
  data="$(jq -nc --arg c "$code" --arg n "$name" --arg b "$boundary" --argjson base "$base" --argjson pk "$perkm" --argjson s "$surge" --argjson t "$tax" --argjson m "$maxkm" '{code:$c,name:$n,boundary:$b,baseCents:$base,perKmCents:$pk,surgePermille:$s,taxPermille:$t,maxKm:$m}')"
  http="$(post /v1/zones "$BEN" "$data")"
  [ "$http" = "201" ] || fail "registerZone $code answered $http: $(cat "$BODY")"
  ZONE="$(J .id)"
}
[ "$(post /v1/zones "$ANN" '{}')" = "403" ] || fail "dispatcher registerZone must be 403"
[ "$(post /v1/zones "$BEN" '{"code":"BAD","name":"Bad","boundary":"POLYGON ((30 50, 32 50, 32 52))","baseCents":100,"perKmCents":10,"surgePermille":0,"taxPermille":0,"maxKm":10}')" = "400" ] || fail "unclosed ring must be 400"
[ "$(post /v1/zones "$BEN" '{"code":"BAD","name":"Bad","boundary":"POINT (30 50)","baseCents":100,"perKmCents":10,"surgePermille":0,"taxPermille":0,"maxKm":10}')" = "400" ] || fail "POINT as zone boundary must be 400"
[ "$(post /v1/zones "$BEN" '{"code":"X","name":"Bad","boundary":"POLYGON ((0 0, 1 0, 1 1, 0 1, 0 0))","baseCents":100,"perKmCents":10,"surgePermille":0,"taxPermille":0,"maxKm":10}')" = "400" ] || fail "bad zone code must be 400"
[ "$(post /v1/zones "$BEN" '{"code":"BAD","name":"Bad","boundary":"POLYGON ((0 0, 1 0, 1 1, 0 1, 0 0))","baseCents":-1,"perKmCents":10,"surgePermille":0,"taxPermille":0,"maxKm":10}')" = "400" ] || fail "negative tariff must be 400"
reg_zone "CEN" "Central" "POLYGON ((30 50, 32 50, 32 52, 30 52, 30 50))" 500 120 200 200 100
CEN_ID="$ZONE"
[ "$(J .code)" = "CEN" ] && [ "$(J .active)" = "true" ] && [ "$(J .baseCents)" = "500" ] && [ "$(J .maxKm)" = "100" ] || fail "CEN body: $(cat "$BODY")"
reg_zone "NOR" "North" "POLYGON ((32.5 50, 34.5 50, 34.5 52, 32.5 52, 32.5 50))" 700 150 300 200 50
NOR_ID="$ZONE"
[ "$(J .code)" = "NOR" ] && [ "$(J .baseCents)" = "700" ] && [ "$(J .maxKm)" = "50" ] || fail "NOR body: $(cat "$BODY")"
[ "$(post /v1/zones "$BEN" '{"code":"CEN","name":"Dup","boundary":"POLYGON ((40 40, 41 40, 41 41, 40 41, 40 40))","baseCents":500,"perKmCents":120,"surgePermille":200,"taxPermille":200,"maxKm":100}')" = "409" ] || fail "duplicate zone code must be 409"
[ "$(post /v1/zones "$BEN" '{"code":"OVL","name":"Overlap","boundary":"POLYGON ((31 51, 32.6 51, 32.6 52.5, 31 52.5, 31 51))","baseCents":500,"perKmCents":120,"surgePermille":200,"taxPermille":200,"maxKm":100}')" = "409" ] || fail "intersecting zone must be 409"
[ "$(get /v1/zones "$ANN")" = "200" ] && [ "$(J 'length')" = "2" ] || fail "zone list: $(cat "$BODY")"
[ "$(get /v1/zones/CEN "$DAN")" = "200" ] && [ "$(J .name)" = "Central" ] || fail "zone read CEN"
[ "$(get /v1/zones/ZZZ "$ANN")" = "404" ] || fail "missing zone must be 404"

say "orders: geometry predicate and validation"
create_order() {
  local tok="$1" number="$2" email="$3" pickup="$4" dropoff="$5" km="$6" kg="$7" express="$8" data http
  data="$(jq -nc --arg n "$number" --arg e "$email" --arg p "$pickup" --arg d "$dropoff" --argjson k "$km" --argjson w "$kg" --argjson x "$express" '{number:$n,customerEmail:$e,pickup:$p,dropoff:$d,distanceKm:$k,weightKg:$w,express:$x}')"
  http="$(post /v1/orders "$tok" "$data")"
  [ "$http" = "201" ] || fail "createOrder $number answered $http: $(cat "$BODY")"
  ORD="$(J .orderId)"
}
[ "$(post /v1/orders "$BEN" '{}')" = "403" ] || fail "admin createOrder must be 403"
[ "$(post /v1/orders "$ANN" '{"number":"ORD-0000","customerEmail":"x@customer.test","pickup":"POINT (10 10)","dropoff":"POINT (31 51)","distanceKm":5,"weightKg":2,"express":false}')" = "400" ] || fail "pickup outside zones must be 400"
[ "$(post /v1/orders "$ANN" '{"number":"ORD-0000","customerEmail":"x@customer.test","pickup":"POINT (30 50)","dropoff":"POINT (31 51)","distanceKm":5,"weightKg":2,"express":false}')" = "400" ] || fail "point on zone boundary must be 400"
[ "$(post /v1/orders "$ANN" '{"number":"ORD-0099","customerEmail":"bad","pickup":"POINT (31 51)","dropoff":"POINT (31 51)","distanceKm":5,"weightKg":2,"express":false}')" = "400" ] || fail "bad email must be 400"
[ "$(post /v1/orders "$ANN" '{"number":"ORD-0099","customerEmail":"x@customer.test","pickup":"POINT (31 51)","dropoff":"POINT (31 51)","distanceKm":0,"weightKg":2,"express":false}')" = "400" ] || fail "zero distance must be 400"

say "O1: CEN -> CEN, 10 km, 4 kg, express"
create_order "$ANN" "ORD-0001" "alice@customer.test" "POINT (31 51)" "POINT (31.5 51.2)" 10 4 true
O1="$ORD"
wait_order "$O1" priced
[ "$(J .pickupZone)" = "CEN" ] && [ "$(J .dropoffZone)" = "CEN" ] || fail "O1 zones: $(cat "$BODY")"
[ "$(J .baseCents)" = "500" ] && [ "$(J .distanceCents)" = "1200" ] && [ "$(J .fuelCents)" = "255" ] && [ "$(J .surgeCents)" = "340" ] && [ "$(J .tollCents)" = "0" ] && [ "$(J .taxCents)" = "459" ] && [ "$(J .totalCents)" = "2754" ] && [ "$(J .quoteNo)" = "Q-0001" ] || fail "O1 pricing: $(cat "$BODY")"
[ "$(J .invoiceCsvKey)" = "invoices/$O1.csv" ] && [ "$(J .pricingKey)" = "priced/$O1.json" ] || fail "O1 keys: $(cat "$BODY")"
[ "$(post /v1/orders "$ANN" '{"number":"ORD-0001","customerEmail":"alice@customer.test","pickup":"POINT (31 51)","dropoff":"POINT (31.5 51.2)","distanceKm":10,"weightKg":4,"express":true}')" = "409" ] || fail "duplicate order number must be 409"

say "O2: CEN -> NOR, 20 km, 12 kg, standard"
create_order "$DAN" "ORD-0002" "bob@customer.test" "POINT (31 51)" "POINT (33.5 51)" 20 12 false
O2="$ORD"
wait_order "$O2" priced
[ "$(J .pickupZone)" = "CEN" ] && [ "$(J .dropoffZone)" = "NOR" ] || fail "O2 zones: $(cat "$BODY")"
[ "$(J .baseCents)" = "700" ] && [ "$(J .distanceCents)" = "3750" ] && [ "$(J .fuelCents)" = "668" ] && [ "$(J .surgeCents)" = "0" ] && [ "$(J .tollCents)" = "250" ] && [ "$(J .taxCents)" = "1074" ] && [ "$(J .totalCents)" = "6442" ] && [ "$(J .quoteNo)" = "Q-0002" ] || fail "O2 pricing: $(cat "$BODY")"

say "O3: NOR -> NOR, 60 km over the zone limit (Go Planner rejects)"
create_order "$ANN" "ORD-0003" "carol@customer.test" "POINT (33 51)" "POINT (33.5 51.5)" 60 5 false
O3="$ORD"
wait_order "$O3" rejected
[ "$(J .reason)" = "too_far" ] && [ "$(J .totalCents)" = "0" ] && [ "$(J .invoiceCsvKey)" = "" ] || fail "O3: $(cat "$BODY")"

say "O4: CEN -> CEN, 60 kg over the weight limit (Go Planner rejects)"
create_order "$ANN" "ORD-0004" "dave@customer.test" "POINT (31 51)" "POINT (31.2 51.5)" 5 60 false
O4="$ORD"
wait_order "$O4" rejected
[ "$(J .reason)" = "too_heavy" ] && [ "$(J .totalCents)" = "0" ] || fail "O4: $(cat "$BODY")"

say "invoice CSV, mail and route desk calls"
[ "$(get "/v1/orders/$O1/invoice.csv" "$ANN")" = "200" ] || fail "O1 invoice download"
grep -q "orderId,number,customerEmail,pickupZone,dropoffZone" "$BODY" || fail "invoice header"
grep -q "$O1" "$BODY" && grep -q "ORD-0001" "$BODY" && grep -q "alice@customer.test" "$BODY" && grep -q "CEN,CEN,10,4,yes,500,1200,255,340,0,459,2754,Q-0001" "$BODY" || fail "O1 invoice row: $(cat "$BODY")"
[ "$(get "/v1/orders/$O2/invoice.csv" "$BEN")" = "200" ] || fail "O2 invoice download"
grep -q "CEN,NOR,20,12,no,700,3750,668,0,250,1074,6442,Q-0002" "$BODY" || fail "O2 invoice row: $(cat "$BODY")"
[ "$(get "/v1/orders/$O3/invoice.csv" "$ANN")" = "404" ] || fail "rejected order invoice must be 404"
[ "$(mail_count "Order priced")" = "2" ] || fail "expected 2 priced mails, got $(mail_count "Order priced")"
[ "$(mail_count "Order rejected")" = "2" ] || fail "expected 2 rejected mails, got $(mail_count "Order rejected")"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .quoteCalls)" = "2" ] && [ "$(J .fuelPermilleTotal)" = "300" ] && [ "$(J .tollCentsTotal)" = "250" ] || fail "route desk stats: $(cat "$BODY")"

say "zone counters and closeZone"
wait_zone "CEN" ".orders" "1"
[ "$(get /v1/zones/CEN "$ANN")" = "200" ] || fail "CEN read"
[ "$(J .revenueCents)" = "2754" ] && [ "$(J .taxCents)" = "459" ] || fail "CEN counters: $(cat "$BODY")"
wait_zone "NOR" ".orders" "1"
[ "$(get /v1/zones/NOR "$ANN")" = "200" ] || fail "NOR read"
[ "$(J .revenueCents)" = "6442" ] && [ "$(J .taxCents)" = "1074" ] || fail "NOR counters: $(cat "$BODY")"
[ "$(post "/v1/zones/$NOR_ID/close" "$ANN" '{}')" = "403" ] || fail "dispatcher closeZone must be 403"
[ "$(post "/v1/zones/$NOR_ID/close" "$BEN" '{}')" = "200" ] || fail "close NOR: $(cat "$BODY")"
[ "$(J .active)" = "false" ] || fail "NOR must be closed: $(cat "$BODY")"
[ "$(post "/v1/zones/$NOR_ID/close" "$BEN" '{}')" = "409" ] || fail "closing twice must be 409"
[ "$(post "/v1/zones/missing/close" "$BEN" '{}')" = "404" ] || fail "closing missing zone must be 404"
[ "$(post /v1/orders "$ANN" '{"number":"ORD-0005","customerEmail":"eve@customer.test","pickup":"POINT (31 51)","dropoff":"POINT (33.5 51)","distanceKm":6,"weightKg":2,"express":false}')" = "409" ] || fail "order into closed zone must be 409"

say "board: SQL counters and ClickHouse metrics"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "dispatcher board must be 403"
[ "$(get /v1/board "$BEN")" = "200" ] || fail "board"
[ "$(J .zones)" = "2" ] && [ "$(J .activeZones)" = "1" ] && [ "$(J .orders)" = "4" ] && [ "$(J .priced)" = "2" ] && [ "$(J .rejected)" = "2" ] && [ "$(J .invoices)" = "2" ] && [ "$(J .distanceKm)" = "30" ] && [ "$(J .revenueCents)" = "9196" ] && [ "$(J .taxCents)" = "1533" ] && [ "$(J .metrics)" = "4" ] && [ "$(J .pricedMetrics)" = "2" ] || fail "board: $(cat "$BODY")"

printf "\nPASS: 101-geofence-pricing (2 zones, 4 orders: 2 priced (2754 and 6442 cents), 2 rejected by Planner (too_far/too_heavy); 2 invoices, 9196 cents revenue, 1533 tax; 4 OrderMetric rows, 2 RouteDesk quotes)\n"
