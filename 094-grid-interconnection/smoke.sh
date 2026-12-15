#!/usr/bin/env bash
# 094-grid-interconnection: interconnection queue of a grid operator.
# Node Api (SQL door), Go CapacityChecker (headroom/voltage from S3 snapshot),
# Python ClusterStudy (upgrade cost and allocation by MW + CSV), ISO mock.
# Seven systems: PostgreSQL, Redis (queue), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the ISO mock (own compose container).
set -euo pipefail
cd "$(dirname "$0")"

PORT=8094
CHECKER_PORT=8095
STUDY_PORT=8096
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-094-body.json
LOG=/tmp/arcod-094.log

say() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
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
" "$1" 2>/dev/null | tr -d '\n'
}
post() { local data="$3"; [ -n "$data" ] || data='{}'; curl -sS -o "$BODY" -w '%{http_code}' -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" --data-binary "$data"; }
get() { curl -sS -o "$BODY" -w '%{http_code}' "$BASE$1" -H "authorization: Bearer $2"; }
get_anon() { curl -sS -o "$BODY" -w '%{http_code}' "$BASE$1"; }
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
wait_app() {
  local id="$1" who="$2" wanted="$3" state=""
  for _ in $(seq 1 180); do
    get "/v1/applications/$id" "$who" >/dev/null 2>&1 || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "$wanted" ] && return 0
    sleep 1
  done
  cat "$BODY" >&2 || true
  fail "application $id never became $wanted"
}
wait_study() {
  local id="$1" who="$2" wanted="$3" state=""
  for _ in $(seq 1 180); do
    get "/v1/studies/$id" "$who" >/dev/null 2>&1 || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "$wanted" ] && return 0
    sleep 1
  done
  cat "$BODY" >&2 || true
  fail "study $id never became $wanted"
}
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- \
    "http://127.0.0.1:8025/api/v1/messages?limit=100" \
    | jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
}
cleanup() {
  arcod_run run --down --impl . >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2; exit 1' ERR

say "stop the previous stack"
cleanup

say "build"
arcod_run check . >/dev/null
arcod_run build --impl . >/dev/null

say "run (Api 8094, CapacityChecker 8095, ClusterStudy 8096, ISO mock 9097)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$CHECKER_PORT/v1/ping" "capacity checker (go)"
wait_health "http://localhost:$STUDY_PORT/v1/ping" "cluster study (python)"
wait_health "http://localhost:9097/healthz" "iso mock"

ENG="$(token eng1)"
APP1="$(token app1)"
APP2="$(token app2)"
REG="$(token reg1)"
[ -n "$ENG" ] && [ -n "$APP1" ] && [ -n "$APP2" ] && [ -n "$REG" ] || fail "keycloak tokens"

say "auth boundaries and feeders"
[ "$(get_anon /v1/board)" = "401" ] || fail "anonymous board must be 401"
[ "$(post /v1/feeders "$APP1" '{"code":"F-X","substation":"North","voltageKv":110,"capacityMw":10,"loadMw":1}')" = "403" ] || fail "applicant must not create feeder"
code="$(post /v1/feeders "$ENG" '{"code":"f-north-1","substation":"North","voltageKv":110,"capacityMw":40,"loadMw":35}')"
[ "$code" = "201" ] || fail "create feeder F1: $code"
F1="$(J .id)"
[ "$(J .code)" = "F-NORTH-1" ] || fail "feeder code normalized"
[ "$(post /v1/feeders "$ENG" '{"code":"F-NORTH-1","substation":"North","voltageKv":110,"capacityMw":40,"loadMw":35}')" = "409" ] || fail "duplicate feeder code must be 409"
[ "$(post /v1/feeders "$ENG" '{"code":"F-BAD","substation":"North","voltageKv":33,"capacityMw":40,"loadMw":35}')" = "400" ] || fail "bad voltage must be 400"
[ "$(post /v1/feeders "$ENG" '{"code":"F-BAD2","substation":"North","voltageKv":110,"capacityMw":10,"loadMw":10}')" = "400" ] || fail "load >= capacity must be 400"
code="$(post /v1/feeders "$ENG" '{"code":"F-NORTH-2","substation":"North","voltageKv":110,"capacityMw":30,"loadMw":20}')"
[ "$code" = "201" ] || fail "create feeder F2: $code"
F2="$(J .id)"
code="$(post /v1/feeders "$ENG" '{"code":"F-SOUTH-1","substation":"South","voltageKv":35,"capacityMw":20,"loadMw":5}')"
[ "$code" = "201" ] || fail "create feeder F3: $code"
F3="$(J .id)"
[ "$(get "/v1/feeders/$F1" "$APP1")" = "200" ] || fail "applicant reads feeder"

say "queue: 4 MW solar on F1 (feasible) and 3 MW wind on F2 (feasible)"
code="$(post "/v1/feeders/$F1/applications" "$APP1" '{"applicantName":"Solar One","technology":"solar","capacityMw":4}')"
[ "$code" = "201" ] || fail "submit app1: $code"
A1="$(J .id)"
[ "$(J .state)" = "queued" ] || fail "app1 must start queued"
[ "$(post "/v1/feeders/$F1/applications" "$APP1" '{"applicantName":"Solar One","technology":"coal","capacityMw":4}')" = "400" ] || fail "bad technology must be 400"
[ "$(post "/v1/feeders/$F1/applications" "$APP1" '{"applicantName":"Solar One","technology":"solar","capacityMw":0}')" = "400" ] || fail "zero capacity must be 400"
wait_app "$A1" "$ENG" "capacity_ok"
[ "$(J .capacityFeasible)" = "true" ] || fail "app1 feasible"
[ "$(J .headroomMw)" = "5" ] || fail "app1 headroom 5"
[ "$(J .constraints)" = "" ] || fail "app1 no constraints"

code="$(post "/v1/feeders/$F2/applications" "$APP2" '{"applicantName":"Wind Two","technology":"wind","capacityMw":3}')"
[ "$code" = "201" ] || fail "submit app2: $code"
A2="$(J .id)"
[ "$(get "/v1/applications/$A1" "$APP2")" = "403" ] || fail "applicant2 must not read applicant1 application"
wait_app "$A2" "$ENG" "capacity_ok"
[ "$(J .headroomMw)" = "10" ] || fail "app2 headroom 10"

say "Go rejects over-headroom (F1 remaining 1 MW) and low-voltage wind (35 kV)"
code="$(post "/v1/feeders/$F1/applications" "$APP2" '{"applicantName":"Gas Three","technology":"gas","capacityMw":3}')"
[ "$code" = "201" ] || fail "submit app3: $code"
A3="$(J .id)"
wait_app "$A3" "$ENG" "rejected"
[ "$(J .capacityFeasible)" = "false" ] || fail "app3 infeasible"
[ "$(J .headroomMw)" = "1" ] || fail "app3 headroom 1 (5 - 4 already enqueued)"
[ "$(J .constraints)" = "insufficient_headroom" ] || fail "app3 constraint: $(J .constraints)"
code="$(post "/v1/feeders/$F3/applications" "$APP1" '{"applicantName":"Wind Four","technology":"wind","capacityMw":2}')"
[ "$code" = "201" ] || fail "submit app4: $code"
A4="$(J .id)"
wait_app "$A4" "$ENG" "rejected"
[ "$(J .constraints)" = "voltage_below_wind_requirement" ] || fail "app4 voltage constraint: $(J .constraints)"
[ "$(mail_count 'Interconnection application rejected')" = "2" ] || fail "two rejection emails"

say "cluster study on North: 4 MW + 3 MW, cost 380000 split 217143 / 162857"
[ "$(post /v1/studies "$APP1" '{"substation":"North"}')" = "403" ] || fail "applicant must not start study"
[ "$(post /v1/studies "$ENG" '{"substation":"South"}')" = "400" ] || fail "study without capacity_ok apps must be 400"
code="$(post /v1/studies "$ENG" '{"substation":"North"}')"
[ "$code" = "201" ] || fail "start study: $code"
STUDY="$(J .id)"
[ "$(J .state)" = "collecting" ] || fail "study collecting"
[ "$(J .members)" = "2" ] || fail "study members 2"
[ "$(J .totalMw)" = "7" ] || fail "study totalMw 7"
wait_study "$STUDY" "$ENG" "approved"
[ "$(get "/v1/studies/$STUDY" "$ENG")" = "200" ] || fail "study read"
[ "$(J .upgradeCostCents)" = "380000" ] || fail "study upgrade cost 380000"
[ "$(J .members)" = "2" ] || fail "study approved members"
case "$(J .isoRef)" in ISO-*) ;; *) fail "iso ref" ;; esac
wait_app "$A1" "$ENG" "approved"
[ "$(J .allocatedCostCents)" = "217143" ] || fail "app1 allocation 217143"
wait_app "$A2" "$ENG" "approved"
[ "$(J .allocatedCostCents)" = "162857" ] || fail "app2 allocation 162857"

say "allocation CSV from Python via S3"
[ "$(get "/v1/studies/$STUDY/allocation.csv" "$REG")" = "200" ] || fail "study csv"
grep -q 'applicationId,applicantEmail,capacityMw,shareBps,allocatedCostCents' "$BODY" || fail "csv header"
grep -q "$A1,app1@grid.test,4,5714,217143" "$BODY" || fail "csv app1 row"
grep -q "$A2,app2@grid.test,3,4285,162857" "$BODY" || fail "csv app2 row"
[ "$(get "/v1/studies/$STUDY/allocation.csv" "$APP1")" = "403" ] || fail "applicant must not read study csv"

say "ISO mock, mail and ClickHouse"
curl -s http://localhost:9097/v1/log -o "$BODY"
[ "$(jq '[.calls[] | select(.kind=="approve")] | length' "$BODY")" = "1" ] || fail "one ISO call"
[ "$(jq -r '[.calls[] | select(.kind=="approve")][0].totalMw' "$BODY")" = "7" ] || fail "ISO totalMw"
[ "$(jq -r '[.calls[] | select(.kind=="approve")][0].upgradeCostCents' "$BODY")" = "380000" ] || fail "ISO cost"
[ "$(mail_count 'Interconnection approved')" = "2" ] || fail "two approval emails"

say "board"
[ "$(get /v1/board "$REG")" = "200" ] || fail "board"
[ "$(J .feeders)" = "3" ] || fail "board feeders"
[ "$(J .applications)" = "4" ] || fail "board applications"
[ "$(J .studies)" = "1" ] || fail "board studies"
[ "$(J .approved)" = "2" ] || fail "board approved"
[ "$(J .rejected)" = "2" ] || fail "board rejected"
[ "$(J .studying)" = "0" ] || fail "board studying"
[ "$(J .totalMw)" = "7" ] || fail "board totalMw"
[ "$(J .totalAllocatedCents)" = "380000" ] || fail "board totalAllocatedCents"
[ "$(J .metrics)" = "1" ] || fail "board metrics"

say "PASS"
