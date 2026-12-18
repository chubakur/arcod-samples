#!/usr/bin/env bash
# 103-rail-freight: admins publish routes and register the wagon fleet (MySQL),
# shippers request wagons. Node Api validates and snapshots to S3; Go Allocator
# re-checks route limits, claims free wagons in Redis KV; Python CarrierDesk
# asks the external RailCarrier for the tariff, computes freight/surcharge/VAT,
# writes the waybill CSV and ShipmentMetric in ClickHouse; a Node job records
# the Invoice row and mails the shipper. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8119
ALLOCATOR_PORT=8120
CARRIER_PORT=8121
MOCK_PORT=9099
BASE="http://localhost:$PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-103-body.json
LOG=/tmp/arcod-103.log
MOCKLOG=/tmp/arcod-103-mock.log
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
    get "/v1/freight/$id" "$ANN" >/dev/null
    state="$(J .state)"
    if [ "$state" = "$want" ]; then return 0; fi
    if [ "$state" != "pending" ]; then fail "request $id became $state, wanted $want: $(cat "$BODY")"; fi
    sleep 1
  done
  fail "request $id stayed pending, wanted $want"
}
wait_wagon_trips() {
  local wagon="$1" want="$2" trips=""
  for _ in $(seq 1 60); do
    get /v1/wagons "$ANN" >/dev/null
    trips="$(jq -r --arg w "$wagon" '.[] | select(.wagonNo == $w) | .trips' "$BODY")"
    [ "$trips" = "$want" ] && return 0
    sleep 0.5
  done
  fail "wagon $wagon trips is $trips, wanted $want"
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

say "rail carrier mock on :$MOCK_PORT"
node mocks/railcarrier.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "rail carrier mock"

say "run (Api 8119, Allocator 8120, CarrierDesk 8121)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$ALLOCATOR_PORT/v1/ping" "allocator (go)"
wait_health "http://localhost:$CARRIER_PORT/v1/ping" "carrierdesk (python)"

ANN="$(token ann)"
DAN="$(token dan)"
BEN="$(token ben)"
[ -n "$ANN" ] && [ -n "$DAN" ] && [ -n "$BEN" ] || fail "keycloak tokens"

say "auth and routes"
[ "$(get /v1/routes none)" = "401" ] || fail "anonymous routes must be 401"
[ "$(post /v1/routes none '{}')" = "401" ] || fail "anonymous registerRoute must be 401"
reg_route() {
  local code="$1" origin="$2" dest="$3" km="$4" type="$5" maxw="$6" maxt="$7" data http
  data="$(jq -nc --arg c "$code" --arg o "$origin" --arg d "$dest" --argjson k "$km" --arg t "$type" --argjson mw "$maxw" --argjson mt "$maxt" '{code:$c,originStation:$o,destinationStation:$d,distanceKm:$k,allowedWagonType:$t,maxWagons:$mw,maxTonsPerWagon:$mt}')"
  http="$(post /v1/routes "$BEN" "$data")"
  [ "$http" = "201" ] || fail "registerRoute $code answered $http: $(cat "$BODY")"
  ROUTE="$(J .id)"
}
[ "$(post /v1/routes "$ANN" '{}')" = "403" ] || fail "shipper registerRoute must be 403"
[ "$(post /v1/routes "$BEN" '{"code":"BAD","originStation":"Moscow-Sort","destinationStation":"Kazan-Sort","distanceKm":800,"allowedWagonType":"hopper","maxWagons":10,"maxTonsPerWagon":70}')" = "400" ] || fail "bad route code must be 400"
[ "$(post /v1/routes "$BEN" '{"code":"RT-009","originStation":"Moscow-Sort","destinationStation":"Kazan-Sort","distanceKm":800,"allowedWagonType":"hopper","maxWagons":0,"maxTonsPerWagon":70}')" = "400" ] || fail "zero maxWagons must be 400"
[ "$(post /v1/routes "$BEN" '{"code":"RT-009","originStation":"Moscow-Sort","destinationStation":"Kazan-Sort","distanceKm":800,"allowedWagonType":"spaceship","maxWagons":10,"maxTonsPerWagon":70}')" = "400" ] || fail "unknown wagon type must be 400"
[ "$(post /v1/routes "$BEN" '{"code":"RT-009","originStation":"Moscow-Sort","destinationStation":"Moscow-Sort","distanceKm":800,"allowedWagonType":"hopper","maxWagons":10,"maxTonsPerWagon":70}')" = "400" ] || fail "same origin and destination must be 400"
reg_route "RT-101" "Moscow-Sort" "Yekaterinburg-Sort" 1400 hopper 20 70
ROUTE1_ID="$ROUTE"
reg_route "RT-102" "Moscow-Sort" "Novosibirsk-Sort" 3300 tank 10 60
ROUTE2_ID="$ROUTE"
reg_route "RT-103" "Kazan-Sort" "Samara-Sort" 400 boxcar 15 68
ROUTE3_ID="$ROUTE"
[ "$(post /v1/routes "$BEN" '{"code":"RT-101","originStation":"Moscow-Sort","destinationStation":"Kazan-Sort","distanceKm":1400,"allowedWagonType":"hopper","maxWagons":20,"maxTonsPerWagon":70}')" = "409" ] || fail "duplicate route code must be 409"
[ "$(get /v1/routes "$ANN")" = "200" ] && [ "$(J 'length')" = "3" ] || fail "route list: $(cat "$BODY")"
[ "$(get /v1/routes/RT-101 "$DAN")" = "200" ] && [ "$(J .originStation)" = "Moscow-Sort" ] || fail "route read RT-101"
[ "$(get /v1/routes/RT-999 "$ANN")" = "404" ] || fail "missing route must be 404"

say "retire RT-103"
[ "$(post "/v1/routes/$ROUTE3_ID/retire" "$ANN" '{}')" = "403" ] || fail "shipper retire must be 403"
[ "$(post "/v1/routes/$ROUTE3_ID/retire" "$BEN" '{}')" = "200" ] || fail "retire RT-103: $(cat "$BODY")"
[ "$(J .active)" = "false" ] || fail "RT-103 must be inactive: $(cat "$BODY")"
[ "$(post "/v1/routes/$ROUTE3_ID/retire" "$BEN" '{}')" = "409" ] || fail "retiring twice must be 409"
[ "$(post "/v1/routes/missing/retire" "$BEN" '{}')" = "404" ] || fail "retiring missing route must be 404"

say "wagons"
reg_wagon() {
  local no="$1" type="$2" cap="$3" data http
  data="$(jq -nc --arg n "$no" --arg t "$type" --argjson c "$cap" '{wagonNo:$n,wagonType:$t,capacityTons:$c}')"
  http="$(post /v1/wagons "$BEN" "$data")"
  [ "$http" = "201" ] || fail "registerWagon $no answered $http: $(cat "$BODY")"
}
[ "$(post /v1/wagons "$ANN" '{}')" = "403" ] || fail "shipper registerWagon must be 403"
[ "$(post /v1/wagons "$BEN" '{"wagonNo":"BAD","wagonType":"hopper","capacityTons":70}')" = "400" ] || fail "bad wagon number must be 400"
[ "$(post /v1/wagons "$BEN" '{"wagonNo":"WGN-0099","wagonType":"tank","capacityTons":5}')" = "400" ] || fail "too small capacity must be 400"
reg_wagon "WGN-0001" hopper 70
reg_wagon "WGN-0002" hopper 70
reg_wagon "WGN-0003" hopper 70
reg_wagon "WGN-0004" hopper 70
reg_wagon "WGN-0005" tank 60
reg_wagon "WGN-0006" tank 60
reg_wagon "WGN-0007" boxcar 68
reg_wagon "WGN-0008" boxcar 68
[ "$(post /v1/wagons "$BEN" '{"wagonNo":"WGN-0001","wagonType":"hopper","capacityTons":70}')" = "409" ] || fail "duplicate wagon must be 409"
[ "$(get /v1/wagons "$ANN")" = "200" ] && [ "$(J 'length')" = "8" ] || fail "wagon list: $(cat "$BODY")"

say "freight: validation"
request_freight() {
  local tok="$1" number="$2" email="$3" name="$4" cargo="$5" route="$6" type="$7" wagons="$8" tons="$9" date="${10}" data http
  data="$(jq -nc --arg n "$number" --arg e "$email" --arg b "$name" --arg c "$cargo" --arg r "$route" --arg t "$type" --argjson w "$wagons" --argjson to "$tons" --arg d "$date" '{number:$n,shipperEmail:$e,shipperName:$b,cargo:$c,routeCode:$r,wagonType:$t,wagons:$w,weightTons:$to,requestedDate:$d}')"
  http="$(post /v1/freight "$tok" "$data")"
  [ "$http" = "201" ] || fail "requestFreight $number answered $http: $(cat "$BODY")"
  REQ="$(J .requestId)"
}
[ "$(post /v1/freight "$BEN" '{}')" = "403" ] || fail "admin requestFreight must be 403"
[ "$(post /v1/freight "$ANN" '{"number":"WR-0000","shipperEmail":"x@shipper.test","shipperName":"Bad","cargo":"Grain","routeCode":"RT-999","wagonType":"hopper","wagons":1,"weightTons":50,"requestedDate":"2026-12-20"}')" = "400" ] || fail "unknown route must be 400"
[ "$(post /v1/freight "$ANN" '{"number":"WR-0099","shipperEmail":"bad","shipperName":"Bad","cargo":"Grain","routeCode":"RT-101","wagonType":"hopper","wagons":1,"weightTons":50,"requestedDate":"2026-12-20"}')" = "400" ] || fail "bad email must be 400"
[ "$(post /v1/freight "$ANN" '{"number":"WR-0099","shipperEmail":"x@shipper.test","shipperName":"Bad","cargo":"Grain","routeCode":"RT-101","wagonType":"hopper","wagons":0,"weightTons":50,"requestedDate":"2026-12-20"}')" = "400" ] || fail "zero wagons must be 400"
[ "$(post /v1/freight "$ANN" '{"number":"WR-0099","shipperEmail":"x@shipper.test","shipperName":"Bad","cargo":"Grain","routeCode":"RT-101","wagonType":"hopper","wagons":1,"weightTons":50,"requestedDate":"2026-13-40"}')" = "400" ] || fail "bad date must be 400"
[ "$(post /v1/freight "$ANN" '{"number":"WR-0099","shipperEmail":"x@shipper.test","shipperName":"Bad","cargo":"Grain","routeCode":"RT-103","wagonType":"boxcar","wagons":1,"weightTons":50,"requestedDate":"2026-12-20"}')" = "409" ] || fail "request on retired route must be 409"

say "L1: RT-101 hopper 2 x 65t, 1400 km -> G-0001, G-0002"
request_freight "$ANN" "WR-0001" "alice@shipper.test" "Alice" "Grain" "RT-101" hopper 2 65 2026-12-20
O1="$REQ"
wait_request "$O1" invoiced
[ "$(J .routeCode)" = "RT-101" ] && [ "$(J .distanceKm)" = "1400" ] || fail "L1 body: $(cat "$BODY")"
[ "$(J .freightCents)" = "336000" ] && [ "$(J .surchargeCents)" = "13440" ] && [ "$(J .vatCents)" = "69888" ] && [ "$(J .totalCents)" = "419328" ] || fail "L1 money: $(cat "$BODY")"
[ "$(J .waybillNo)" = "WB-WR-0001" ] && [ "$(J .rateNo)" = "R-0001" ] || fail "L1 refs: $(cat "$BODY")"
[ "$(J .wagonSummary)" = "WGN-0001,WGN-0002" ] || fail "L1 wagons: $(cat "$BODY")"
[ "$(post /v1/freight "$ANN" '{"number":"WR-0001","shipperEmail":"alice@shipper.test","shipperName":"Alice","cargo":"Grain","routeCode":"RT-101","wagonType":"hopper","wagons":2,"weightTons":65,"requestedDate":"2026-12-20"}')" = "409" ] || fail "duplicate request number must be 409"

say "L2: RT-102 tank 1 x 55t, 3300 km -> G-0005"
request_freight "$DAN" "WR-0002" "bob@shipper.test" "Bob" "Crude oil" "RT-102" tank 1 55 2026-12-21
O2="$REQ"
wait_request "$O2" invoiced
[ "$(J .freightCents)" = "528000" ] && [ "$(J .surchargeCents)" = "42240" ] && [ "$(J .vatCents)" = "114048" ] && [ "$(J .totalCents)" = "684288" ] || fail "L2 money: $(cat "$BODY")"
[ "$(J .waybillNo)" = "WB-WR-0002" ] && [ "$(J .rateNo)" = "R-0002" ] && [ "$(J .wagonSummary)" = "WGN-0005" ] || fail "L2 refs: $(cat "$BODY")"

say "L3: 75t on a 70t route limit (Go Allocator rejects)"
request_freight "$ANN" "WR-0003" "carol@shipper.test" "Carol" "Coal" "RT-101" hopper 2 75 2026-12-22
O3="$REQ"
wait_request "$O3" rejected
[ "$(J .reason)" = "weight_limit" ] && [ "$(J .totalCents)" = "0" ] && [ "$(J .waybillCsvKey)" = "" ] || fail "L3: $(cat "$BODY")"

say "L4: 3 hoppers on the same date, only 2 free (Go Allocator rejects, releases claims)"
request_freight "$ANN" "WR-0004" "dave@shipper.test" "Dave" "Grain" "RT-101" hopper 3 60 2026-12-20
O4="$REQ"
wait_request "$O4" rejected
[ "$(J .reason)" = "not_enough_wagons" ] && [ "$(J .totalCents)" = "0" ] || fail "L4: $(cat "$BODY")"

say "L5: boxcar on a hopper route (Go Allocator rejects)"
request_freight "$DAN" "WR-0005" "eve@shipper.test" "Eve" "Furniture" "RT-101" boxcar 1 40 2026-12-23
O5="$REQ"
wait_request "$O5" rejected
[ "$(J .reason)" = "wagon_type_not_allowed" ] || fail "L5: $(cat "$BODY")"

say "waybill CSV, mail and carrier calls"
[ "$(get "/v1/freight/$O1/waybill.csv" "$ANN")" = "200" ] || fail "L1 waybill download"
grep -q "requestId,number,waybillNo,shipperEmail,routeCode,originStation,destinationStation,distanceKm,wagonType,wagons,weightTons,wagonNos,freightCents,surchargeCents,vatCents,totalCents,rateNo" "$BODY" || fail "waybill header"
grep -q "$O1,WR-0001,WB-WR-0001,alice@shipper.test,RT-101,Moscow-Sort,Yekaterinburg-Sort,1400,hopper,2,65,WGN-0001|WGN-0002,336000,13440,69888,419328,R-0001" "$BODY" || fail "L1 waybill row: $(cat "$BODY")"
[ "$(get "/v1/freight/$O2/waybill.csv" "$BEN")" = "200" ] || fail "L2 waybill download"
grep -q "$O2,WR-0002,WB-WR-0002,bob@shipper.test,RT-102,Moscow-Sort,Novosibirsk-Sort,3300,tank,1,55,WGN-0005,528000,42240,114048,684288,R-0002" "$BODY" || fail "L2 waybill row: $(cat "$BODY")"
[ "$(get "/v1/freight/$O3/waybill.csv" "$ANN")" = "404" ] || fail "rejected request waybill must be 404"
[ "$(mail_count "Invoice issued")" = "2" ] || fail "expected 2 issued mails, got $(mail_count "Invoice issued")"
[ "$(mail_count "Freight rejected")" = "3" ] || fail "expected 3 rejected mails, got $(mail_count "Freight rejected")"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .tariffCalls)" = "2" ] && [ "$(J .perWagonTotal)" = "696000" ] && [ "$(J .surchargeBpsTotal)" = "1200" ] || fail "carrier stats: $(cat "$BODY")"

say "route and wagon counters"
[ "$(get /v1/routes/RT-101 "$ANN")" = "200" ] || fail "RT-101 read"
[ "$(J .requests)" = "4" ] && [ "$(J .invoiced)" = "1" ] && [ "$(J .shippedTons)" = "130" ] && [ "$(J .billedCents)" = "419328" ] || fail "RT-101 counters: $(cat "$BODY")"
[ "$(get /v1/routes/RT-102 "$ANN")" = "200" ] || fail "RT-102 read"
[ "$(J .requests)" = "1" ] && [ "$(J .invoiced)" = "1" ] && [ "$(J .shippedTons)" = "55" ] && [ "$(J .billedCents)" = "684288" ] || fail "RT-102 counters: $(cat "$BODY")"
wait_wagon_trips "WGN-0001" "1"
wait_wagon_trips "WGN-0002" "1"
wait_wagon_trips "WGN-0005" "1"

say "board: SQL counters and ClickHouse metrics"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "shipper board must be 403"
[ "$(get /v1/board "$BEN")" = "200" ] || fail "board"
[ "$(J .routes)" = "3" ] && [ "$(J .activeRoutes)" = "2" ] && [ "$(J .wagons)" = "8" ] && [ "$(J .activeWagons)" = "8" ] && [ "$(J .requests)" = "5" ] && [ "$(J .invoiced)" = "2" ] && [ "$(J .rejected)" = "3" ] && [ "$(J .invoices)" = "2" ] && [ "$(J .freightCents)" = "864000" ] && [ "$(J .surchargeCents)" = "55680" ] && [ "$(J .vatCents)" = "183936" ] && [ "$(J .totalCents)" = "1103616" ] && [ "$(J .metrics)" = "5" ] && [ "$(J .invoicedMetrics)" = "2" ] || fail "board: $(cat "$BODY")"

printf "\nPASS: 103-rail-freight (3 routes/8 wagons, 5 requests: 2 invoiced (419328 and 684288 cents), 3 rejected by Allocator (weight_limit, not_enough_wagons, wagon_type_not_allowed); 2 invoices, 1103616 cents total; 5 ShipmentMetric rows, 2 RailCarrier tariffs)\n"
