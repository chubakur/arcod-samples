#!/usr/bin/env bash
# 099-waste-registry: licensed haulers submit waste manifests, Go Inspector
# checks classes and the daily site quota in Redis KV, Python Monitor calls
# the external LandfillGate service and writes fees/CSV/ClickHouse metrics,
# Node records disposals and mails decisions, the regulator publishes reports.
# Seven systems: Postgres, Redis (cache + queue), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the LandfillGate mock. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8091
INSPECTOR_PORT=8092
MONITOR_PORT=8093
MOCK_PORT=9095
BASE="http://localhost:$PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-099-body.json
LOG=/tmp/arcod-099.log
MOCKLOG=/tmp/arcod-099-mock.log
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
wait_manifest() {
  local id="$1" want="$2" state=""
  for _ in $(seq 1 120); do
    get "/v1/manifests/$id" "$CLARA" >/dev/null
    state="$(J .state)"
    if [ "$state" = "$want" ]; then return 0; fi
    if [ "$state" != "queued" ]; then fail "manifest $id became $state, wanted $want: $(cat "$BODY")"; fi
    sleep 1
  done
  fail "manifest $id stayed queued, wanted $want"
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

say "landfill gate mock on :$MOCK_PORT"
node mocks/landfill.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "landfill gate mock"

say "run (Api 8091, Inspector 8092, Monitor 8093)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$INSPECTOR_PORT/v1/ping" "inspector (go)"
wait_health "http://localhost:$MONITOR_PORT/v1/ping" "monitor (python)"

ANN="$(token ann)"
DAN="$(token dan)"
BEN="$(token ben)"
CLARA="$(token clara)"
OPS="$(token ops)"
[ -n "$ANN" ] && [ -n "$DAN" ] && [ -n "$BEN" ] && [ -n "$CLARA" ] && [ -n "$OPS" ] || fail "keycloak tokens"

say "auth, carriers and sites"
[ "$(post /v1/carriers none '{}')" = "401" ] || fail "anonymous registerCarrier must be 401"
[ "$(post /v1/carriers "$CLARA" '{"name":"Reg","code":"REG","licenseNo":"LIC-2026-009","licenseUntil":"2027-01-01","classes":"A"}')" = "403" ] || fail "regulator registerCarrier must be 403"
[ "$(post /v1/carriers "$ANN" '{"name":"EcoTrans","code":"ETR","licenseNo":"LIC-2026-001","licenseUntil":"2027-12-31","classes":"A,B"}')" = "201" ] || fail "register ann carrier: $(cat "$BODY")"
[ "$(J .code)" = "ETR" ] && [ "$(J .licenseNo)" = "LIC-2026-001" ] && [ "$(J .classes)" = "A,B" ] || fail "ann carrier body: $(cat "$BODY")"
[ "$(post /v1/carriers "$ANN" '{"name":"EcoTrans","code":"ETR","licenseNo":"LIC-2026-001","licenseUntil":"2027-12-31","classes":"A,B"}')" = "409" ] || fail "second carrier must be 409"
[ "$(post /v1/carriers "$DAN" '{"name":"CleanCity","code":"CCY","licenseNo":"LIC-2026-014","licenseUntil":"2028-01-31","classes":"A,B,C"}')" = "201" ] || fail "register dan carrier: $(cat "$BODY")"
[ "$(post /v1/carriers "$DAN" '{"name":"Dup Code","code":"ETR","licenseNo":"LIC-2026-015","licenseUntil":"2028-01-31","classes":"A"}')" = "409" ] || fail "duplicate carrier code must be 409"
[ "$(post /v1/carriers "$BEN" '{"name":"GreenWay","code":"GWN","licenseNo":"LIC-2025-007","licenseUntil":"2026-06-30","classes":"A,B,C"}')" = "201" ] || fail "register ben carrier: $(cat "$BODY")"
[ "$(post /v1/carriers "$ANN" '{"name":"Bad","code":"BAD","licenseNo":"NOPE","licenseUntil":"2027-01-01","classes":"A"}')" = "400" ] || fail "bad license number must be 400"
[ "$(post /v1/carriers "$ANN" '{"name":"Bad","code":"BAD","licenseNo":"LIC-2026-020","licenseUntil":"2027-01-01","classes":"D"}')" = "400" ] || fail "bad class must be 400"
[ "$(get /v1/carrier "$ANN")" = "200" ] && [ "$(J .code)" = "ETR" ] && [ "$(J .classes)" = "A,B" ] || fail "ann carrier profile: $(cat "$BODY")"
[ "$(post /v1/sites "$ANN" '{"name":"Polygon North","code":"PLN","dailyLimitKg":1000,"acceptedClasses":"A,B","priceCentsPerKg":12}')" = "403" ] || fail "carrier registerSite must be 403"
[ "$(post /v1/sites "$CLARA" '{"name":"Polygon North","code":"PLN","dailyLimitKg":1000,"acceptedClasses":"A,B","priceCentsPerKg":12}')" = "201" ] || fail "register PLN: $(cat "$BODY")"
S1="$(J .id)"
[ "$(J .dailyLimitKg)" = "1000" ] && [ "$(J .acceptedClasses)" = "A,B" ] && [ "$(J .priceCentsPerKg)" = "12" ] && [ "$(J .manifests)" = "0" ] || fail "site PLN body: $(cat "$BODY")"
[ "$(post /v1/sites "$CLARA" '{"name":"Polygon South","code":"PLS","dailyLimitKg":500,"acceptedClasses":"A,B,C","priceCentsPerKg":15}')" = "201" ] || fail "register PLS: $(cat "$BODY")"
S2="$(J .id)"
[ "$(post /v1/sites "$CLARA" '{"name":"Dup","code":"PLN","dailyLimitKg":100,"acceptedClasses":"A","priceCentsPerKg":5}')" = "409" ] || fail "duplicate site code must be 409"
[ "$(post /v1/sites "$CLARA" '{"name":"Bad","code":"XXX","dailyLimitKg":100,"acceptedClasses":"D","priceCentsPerKg":5}')" = "400" ] || fail "bad site class must be 400"
[ "$(get /v1/sites "$ANN")" = "200" ] && [ "$(J 'length')" = "2" ] || fail "site list: $(cat "$BODY")"
[ "$(get "/v1/sites/$S1" "$DAN")" = "200" ] && [ "$(J .code)" = "PLN" ] || fail "site read"

say "manifest validation and licence gate"
[ "$(post "/v1/sites/$S1/manifests" "$CLARA" '{"reference":"MAN-001","wasteClass":"A","weightKg":100}')" = "403" ] || fail "regulator submitManifest must be 403"
[ "$(post "/v1/sites/$S1/manifests" "$ANN" '{"reference":"bad","wasteClass":"A","weightKg":100}')" = "400" ] || fail "bad reference must be 400"
[ "$(post "/v1/sites/$S1/manifests" "$ANN" '{"reference":"MAN-009","wasteClass":"A","weightKg":0}')" = "400" ] || fail "zero weight must be 400"
[ "$(post "/v1/sites/$S1/manifests" "$ANN" '{"reference":"MAN-009","wasteClass":"D","weightKg":10}')" = "400" ] || fail "bad waste class must be 400"
[ "$(post "/v1/sites/missing/manifests" "$ANN" '{"reference":"MAN-009","wasteClass":"A","weightKg":10}')" = "404" ] || fail "unknown site must be 404"
[ "$(post "/v1/sites/$S1/manifests" "$BEN" '{"reference":"MAN-001","wasteClass":"A","weightKg":100}')" = "409" ] || fail "expired licence must be 409"

submit_manifest() {
  local token="$1" site="$2" ref="$3" cls="$4" weight="$5" data http
  data="$(jq -nc --arg r "$ref" --arg c "$cls" --argjson w "$weight" '{reference:$r,wasteClass:$c,weightKg:$w}')"
  http="$(post "/v1/sites/$site/manifests" "$token" "$data")"
  [ "$http" = "201" ] || fail "submitManifest $ref answered $http: $(cat "$BODY")"
  MANIFEST="$(J .manifestId)"
}

say "manifest 1: accepted within daily quota"
submit_manifest "$ANN" "$S1" "MAN-001" "A" 400
M1="$MANIFEST"
[ "$(post "/v1/sites/$S1/manifests" "$ANN" '{"reference":"MAN-001","wasteClass":"A","weightKg":400}')" = "409" ] || fail "duplicate manifest reference must be 409"
wait_manifest "$M1" accepted
[ "$(J .acceptedKg)" = "400" ] && [ "$(J .rejectedKg)" = "0" ] && [ "$(J .reason)" = "ok" ] && [ "$(J .ticketNo)" = "T-PLN-0001" ] && [ "$(J .gate)" = "GATE-1" ] && [ "$(J .levyCents)" = "800" ] && [ "$(J .feeCents)" = "5600" ] || fail "M1: $(cat "$BODY")"

say "manifest 2: class not allowed at site"
submit_manifest "$DAN" "$S1" "MAN-001" "C" 300
M2="$MANIFEST"
wait_manifest "$M2" rejected
[ "$(J .acceptedKg)" = "0" ] && [ "$(J .rejectedKg)" = "300" ] && [ "$(J .reason)" = "class_not_allowed" ] && [ "$(J .ticketNo)" = "" ] && [ "$(J .gate)" = "" ] && [ "$(J .levyCents)" = "0" ] && [ "$(J .feeCents)" = "0" ] || fail "M2: $(cat "$BODY")"

say "manifest 3: partial daily quota at site PLN"
submit_manifest "$ANN" "$S1" "MAN-002" "B" 700
M3="$MANIFEST"
wait_manifest "$M3" partial
[ "$(J .acceptedKg)" = "600" ] && [ "$(J .rejectedKg)" = "100" ] && [ "$(J .reason)" = "partial_limit" ] && [ "$(J .ticketNo)" = "T-PLN-0002" ] && [ "$(J .gate)" = "GATE-2" ] && [ "$(J .levyCents)" = "1200" ] && [ "$(J .feeCents)" = "8400" ] || fail "M3: $(cat "$BODY")"

say "manifest 4: accepted at site PLS"
submit_manifest "$DAN" "$S2" "MAN-002" "C" 200
M4="$MANIFEST"
wait_manifest "$M4" accepted
[ "$(J .acceptedKg)" = "200" ] && [ "$(J .rejectedKg)" = "0" ] && [ "$(J .reason)" = "ok" ] && [ "$(J .ticketNo)" = "T-PLS-0003" ] && [ "$(J .gate)" = "GATE-1" ] && [ "$(J .levyCents)" = "400" ] && [ "$(J .feeCents)" = "3400" ] || fail "M4: $(cat "$BODY")"

say "manifest 5: site PLN daily quota exhausted"
submit_manifest "$DAN" "$S1" "MAN-003" "A" 100
M5="$MANIFEST"
wait_manifest "$M5" rejected
[ "$(J .acceptedKg)" = "0" ] && [ "$(J .rejectedKg)" = "100" ] && [ "$(J .reason)" = "daily_limit" ] && [ "$(J .ticketNo)" = "" ] && [ "$(J .feeCents)" = "0" ] || fail "M5: $(cat "$BODY")"

say "manifest 6: partial daily quota at site PLS"
submit_manifest "$ANN" "$S2" "MAN-003" "B" 500
M6="$MANIFEST"
wait_manifest "$M6" partial
[ "$(J .acceptedKg)" = "300" ] && [ "$(J .rejectedKg)" = "200" ] && [ "$(J .reason)" = "partial_limit" ] && [ "$(J .ticketNo)" = "T-PLS-0004" ] && [ "$(J .gate)" = "GATE-2" ] && [ "$(J .levyCents)" = "600" ] && [ "$(J .feeCents)" = "5100" ] || fail "M6: $(cat "$BODY")"

say "manifest read access, ticket CSV and mail"
[ "$(get "/v1/manifests/$M1" "$ANN")" = "200" ] && [ "$(J .state)" = "accepted" ] && [ "$(J .reference)" = "MAN-001" ] || fail "owner manifest read"
[ "$(get "/v1/manifests/$M1" "$DAN")" = "403" ] || fail "foreign hauler manifest read must be 403"
[ "$(get "/v1/manifests/$M1" "$CLARA")" = "200" ] || fail "regulator manifest read"
[ "$(get "/v1/manifests/$M1/ticket.csv" "$ANN")" = "200" ] || fail "ticket CSV download"
grep -q "manifestId,siteCode,carrierCode,reference" "$BODY" || fail "ticket CSV header"
grep -q "$M1" "$BODY" && grep -q "MAN-001" "$BODY" && grep -q "T-PLN-0001" "$BODY" && grep -q "GATE-1" "$BODY" && grep -q ",5600" "$BODY" || fail "ticket CSV row: $(cat "$BODY")"
[ "$(get "/v1/manifests/$M1/ticket.csv" "$DAN")" = "403" ] || fail "foreign hauler CSV must be 403"
[ "$(get "/v1/manifests/$M2/ticket.csv" "$DAN")" = "200" ] || fail "rejected manifest CSV download"
grep -q "class_not_allowed" "$BODY" && grep -q "rejected" "$BODY" || fail "rejected ticket CSV: $(cat "$BODY")"
[ "$(mail_count "Waste manifest decision")" = "6" ] || fail "expected 6 decision mails, got $(mail_count "Waste manifest decision")"

say "external LandfillGate called only for accepted weight"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .calls)" = "4" ] || fail "LandfillGate calls: $(cat "$BODY")"
[ "$(J '.bySite["PLN"]')" = "2" ] || fail "LandfillGate bySite PLN: $(cat "$BODY")"
[ "$(J '.bySite["PLS"]')" = "2" ] || fail "LandfillGate bySite PLS: $(cat "$BODY")"
[ "$(J .totalKg)" = "1500" ] || fail "LandfillGate totalKg: $(cat "$BODY")"

say "site counters and regulator report"
[ "$(get "/v1/sites/$S1" "$CLARA")" = "200" ] && [ "$(J .manifests)" = "4" ] && [ "$(J .acceptedKg)" = "1000" ] && [ "$(J .rejectedKg)" = "500" ] && [ "$(J .feeCents)" = "14000" ] || fail "site PLN counters: $(cat "$BODY")"
[ "$(get "/v1/sites/$S2" "$DAN")" = "200" ] && [ "$(J .manifests)" = "2" ] && [ "$(J .acceptedKg)" = "500" ] && [ "$(J .rejectedKg)" = "200" ] && [ "$(J .feeCents)" = "8500" ] || fail "site PLS counters: $(cat "$BODY")"
[ "$(post "/v1/sites/$S1/report" "$ANN" '{}')" = "403" ] || fail "carrier publishReport must be 403"
[ "$(post "/v1/sites/$S1/report" "$CLARA" '{}')" = "201" ] || fail "publish PLN report"
[ "$(J .rows)" = "2" ] && [ "$(J .key)" = "reports/$S1.csv" ] || fail "PLN report ack: $(cat "$BODY")"
[ "$(get "/v1/sites/$S1/report.csv" "$ANN")" = "403" ] || fail "carrier report CSV must be 403"
[ "$(get "/v1/sites/$S1/report.csv" "$CLARA")" = "200" ] || fail "PLN report CSV download"
grep -q "siteId,siteCode,carrierCode,reference" "$BODY" || fail "report CSV header"
grep -q "MAN-001" "$BODY" && grep -q "MAN-002" "$BODY" && grep -q "T-PLN-0001" "$BODY" && grep -q "GATE-2" "$BODY" || fail "PLN report rows: $(cat "$BODY")"
if grep -q "CCY" "$BODY"; then fail "rejected manifest leaked into PLN report"; fi
[ "$(wc -l < "$BODY" | tr -d ' ')" = "3" ] || fail "PLN report lines: $(wc -l < "$BODY")"
[ "$(post "/v1/sites/$S2/report" "$CLARA" '{}')" = "201" ] || fail "publish PLS report"
[ "$(J .rows)" = "2" ] || fail "PLS report rows: $(cat "$BODY")"
[ "$(get "/v1/sites/$S2/report.csv" "$CLARA")" = "200" ] || fail "PLS report CSV download"
grep -q "CCY" "$BODY" && grep -q "ETR" "$BODY" && grep -q "T-PLS-0003" "$BODY" && grep -q "T-PLS-0004" "$BODY" || fail "PLS report rows: $(cat "$BODY")"
[ "$(wc -l < "$BODY" | tr -d ' ')" = "3" ] || fail "PLS report lines: $(wc -l < "$BODY")"

say "board and OLAP"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "carrier board must be 403"
[ "$(get /v1/board "$CLARA")" = "403" ] || fail "regulator board must be 403"
[ "$(get /v1/board "$OPS")" = "200" ] || fail "board"
[ "$(J .carriers)" = "3" ] && [ "$(J .sites)" = "2" ] && [ "$(J .manifests)" = "6" ] && [ "$(J .disposals)" = "6" ] && [ "$(J .accepted)" = "2" ] && [ "$(J .partial)" = "2" ] && [ "$(J .rejected)" = "2" ] && [ "$(J .acceptedKg)" = "1500" ] && [ "$(J .rejectedKg)" = "700" ] && [ "$(J .feeCents)" = "22500" ] && [ "$(J .metrics)" = "6" ] || fail "board: $(cat "$BODY")"

printf "\nPASS: 099-waste-registry (3 carriers, 2 sites, 6 manifests, 1500 kg accepted, 700 kg rejected, 22500 cents, 6 metrics, 4 gate calls)\n"
