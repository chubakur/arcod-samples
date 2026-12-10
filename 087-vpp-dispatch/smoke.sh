#!/usr/bin/env bash
# 087-vpp-dispatch: an operator onboards sites with a sealed day-ahead plan,
# meters an hour, Go closes the window into S3 + ClickHouse, Python prices the
# imbalance and calls the grid operator, Node books the settlement; setpoints
# travel to the site agent through the queue and the operator board is live.
# Seven systems: PostgreSQL, Redis (queue + kv + stream), MinIO/S3, Keycloak,
# Mailpit, ClickHouse, the grid operator mock.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8097
TRACK_PORT=8098
SETTLE_PORT=8099
MOCK_PORT=9098
BASE="http://localhost:$PORT"
MOCK="http://127.0.0.1:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-087-body.json
LOG=/tmp/arcod-087.log
MOCKLOG=/tmp/arcod-087-mock.log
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
post_key() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "x-site-key: $2" --data-binary "$3"; }
post_anon() { local d="${2-}"; [ -n "$d" ] || d='{}'; curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" --data-binary "$d"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- \
    "http://127.0.0.1:8025/api/v1/messages?limit=100" | jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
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
wait_window_closed() {
  local id="$1" state=""
  for _ in $(seq 1 120); do
    get "/v1/windows/$id" "$OPS" >/dev/null || true
    state="$(J .state 2>/dev/null || true)"
    # The chain is quick: closed and settled are both past the close.
    { [ "$state" = "closed" ] || [ "$state" = "settled" ]; } && return 0
    sleep 1
  done
  fail "window $id stayed $state, wanted closed or settled"
}
wait_settled() {
  local window="$1" state=""
  for _ in $(seq 1 120); do
    get "/v1/windows/$window/settlement" "$OPS" >/dev/null || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "ready" ] && return 0
    sleep 1
  done
  fail "settlement of $window stayed $state, wanted ready"
}
wait_command() {
  local id="$1" want="$2" phase=""
  for _ in $(seq 1 60); do
    get "/v1/commands/$id" "$OPS" >/dev/null || true
    phase="$(J .phase 2>/dev/null || true)"
    [ "$phase" = "$want" ] && return 0
    sleep 1
  done
  fail "command $id stayed $phase, wanted $want"
}
ws_board() {
  cat > /tmp/arcod-087-ws.mjs <<'JS'
import { appendFileSync } from 'node:fs';
const [url, file] = process.argv.slice(2);
appendFileSync(file, '');
const ws = new WebSocket(url);
const timer = setTimeout(() => { console.log('timeout'); process.exit(1); }, 15000);
ws.onopen = () => appendFileSync(file, 'open\n');
ws.onmessage = (event) => {
  const text = String(event.data);
  if (text.includes('"kind":"dispatch"')) {
    appendFileSync(file, 'dispatch\n');
    clearTimeout(timer);
    ws.close();
    process.exit(0);
  }
};
ws.onerror = () => { console.log('error'); process.exit(1); };
JS
  local out=/tmp/arcod-087-ws.out
  rm -f "$out"
  node /tmp/arcod-087-ws.mjs "ws://localhost:$PORT/ws?topic=board&token=$OPS" "$out" >/tmp/arcod-087-ws.log 2>&1 &
  local pid=$!
  sleep 1
  local status
  status=$(post "/v1/sites/$SITE1/dispatch" "$OPS" '{"targetKw":-20,"minutes":5}')
  [ "$status" = "202" ] || fail "dispatch during ws check answered $status: $(cat "$BODY")"
  local waited=0
  while [ "$waited" -lt 20 ]; do
    grep -q dispatch "$out" 2>/dev/null && break
    sleep 1
    waited=$((waited + 1))
  done
  kill "$pid" >/dev/null 2>&1 || true
  grep -q open "$out" 2>/dev/null || fail "websocket never opened: $(cat /tmp/arcod-087-ws.log 2>/dev/null)"
  grep -q dispatch "$out" 2>/dev/null || fail "the board heard no dispatch event"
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
pkill -f 'mocks/grid.mjs' >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
printf "%s\n" "$CHECK_OUT" | tail -1

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "run"
node mocks/grid.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 40); do
  curl -fsS "$MOCK/health" >/dev/null 2>&1 && break
  sleep 0.25
done
curl -fsS "$MOCK/health" >/dev/null || fail "grid mock did not start"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "http://localhost:$TRACK_PORT/v1/ping" "go tracker"
wait_health "http://localhost:$SETTLE_PORT/v1/ping" "python settler"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + clickhouse + grid mock"

OPS="$(token ops)"
AGENT="$(token agent)"
[ -n "$OPS" ] && [ -n "$AGENT" ] || fail "no tokens"

say "an anonymous board is 401, an agent token is 403"
STATUS=$(get /v1/board none)
[ "$STATUS" = "401" ] || fail "anonymous board answered $STATUS"
STATUS=$(get /v1/board "$AGENT")
[ "$STATUS" = "403" ] || fail "agent board answered $STATUS, expected 403"
STATUS=$(post /v1/sites "$AGENT" '{"code":"X1","name":"x","kind":"battery","capacityKw":10,"tariffCentsPerKwh":10,"ownerEmail":"x@vpp.test"}')
[ "$STATUS" = "403" ] || fail "agent registerSite answered $STATUS, expected 403"

say "the operator onboards a battery and receives the meter key once"
STATUS=$(post /v1/sites "$OPS" '{"code":"bat-1","name":"Battery One","kind":"battery","capacityKw":120,"tariffCentsPerKwh":20,"ownerEmail":"owner@vpp.test"}')
[ "$STATUS" = "201" ] || fail "registerSite answered $STATUS: $(cat "$BODY")"
SITE1="$(J .site.id)"
KEY1="$(J .siteKey)"
[ -n "$SITE1" ] && [ -n "$KEY1" ] || fail "registerSite carried no id/key"
[ "$(J .site.planKey)" = "plans/$SITE1.json" ] || fail "planKey $(J .site.planKey)"
[ "$(jq 'has("keyHash")' "$BODY")" = "false" ] || fail "the answer leaks the key digest"
echo "site $SITE1 plan $(J .site.planKey)"

STATUS=$(post /v1/sites "$OPS" '{"code":"BAT-1","name":"Dup","kind":"battery","capacityKw":10,"tariffCentsPerKwh":10,"ownerEmail":"d@vpp.test"}')
[ "$STATUS" = "409" ] || fail "duplicate code answered $STATUS, expected 409"

STATUS=$(get /v1/sites "$OPS")
[ "$STATUS" = "200" ] || fail "listSites answered $STATUS"
[ "$(J .total)" = "1" ] || fail "listSites total $(J .total)"
[ "$(jq '[.items[] | has("keyHash")] | any' "$BODY")" = "false" ] || fail "listSites leaks a digest"

say "an hourly window opens against the sealed nomination (hour 3 = 5 kW)"
STATUS=$(post "/v1/sites/$SITE1/windows" "$OPS" '{"hour":3}')
[ "$STATUS" = "201" ] || fail "openWindow answered $STATUS: $(cat "$BODY")"
WIN="$(J .id)"
[ "$(J .planKw)" = "5" ] || fail "window planKw $(J .planKw), expected 5"
[ "$(J .state)" = "open" ] || fail "window state $(J .state)"
STATUS=$(post "/v1/sites/$SITE1/windows" "$OPS" '{"hour":3}')
[ "$STATUS" = "409" ] || fail "duplicate window answered $STATUS, expected 409"

say "a wrong meter key is 401; three readings are accepted"
STATUS=$(post_key /v1/telemetry wrong_key "{\"windowId\":\"$WIN\",\"wh\":1000,\"last\":false}")
[ "$STATUS" = "401" ] || fail "wrong key answered $STATUS: $(cat "$BODY")"
STATUS=$(post_anon /v1/telemetry "{\"windowId\":\"$WIN\",\"wh\":1000,\"last\":false}")
[ "$STATUS" = "401" ] || fail "keyless reading answered $STATUS"
for reading in '{"wh":1000,"last":false}' '{"wh":1500,"last":false}' '{"wh":500,"last":true}'; do
  body="{\"windowId\":\"$WIN\",$(printf '%s' "$reading" | sed 's/^{//')"
  STATUS=$(post_key /v1/telemetry "$KEY1" "$body")
  [ "$STATUS" = "202" ] || fail "reading answered $STATUS: $(cat "$BODY")"
done
say "go closes the window: one counter, one S3 snapshot, one clickhouse row"
wait_window_closed "$WIN"
STATUS=$(post_key /v1/telemetry "$KEY1" "{\"windowId\":\"$WIN\",\"wh\":10,\"last\":false}")
[ "$STATUS" = "409" ] || fail "a reading after close answered $STATUS, expected 409"
get "/v1/windows/$WIN" "$OPS" >/dev/null
[ "$(J .totalWh)" = "3000" ] || fail "window totalWh $(J .totalWh), expected 3000"
[ "$(J .readings)" = "3" ] || fail "window readings $(J .readings), expected 3"
[ "$(J .snapshotKey)" = "windows/$WIN.json" ] || fail "snapshotKey $(J .snapshotKey)"

say "python prices the imbalance: 3 kWh metered, 5 kWh nominated, -2 kWh at 1.5x20c"
wait_settled "$WIN"
get "/v1/windows/$WIN/settlement" "$OPS" >/dev/null
SET="$(J .id)"
[ "$(J .meteredWh)" = "3000" ] || fail "settlement meteredWh $(J .meteredWh)"
[ "$(J .plannedWh)" = "5000" ] || fail "settlement plannedWh $(J .plannedWh)"
[ "$(J .imbalanceWh)" = "-2000" ] || fail "settlement imbalanceWh $(J .imbalanceWh)"
[ "$(J .amountCents)" = "60" ] || fail "settlement amountCents $(J .amountCents), expected 60"
[ "$(J .gridRef)" = "GRID-0001" ] || fail "settlement gridRef $(J .gridRef)"
[ "$(J .state)" = "ready" ] || fail "settlement state $(J .state)"
echo "settlement $SET: $(J .imbalanceWh) Wh, $(J .amountCents) cents, $(J .gridRef)"

say "the grid operator heard exactly that imbalance"
[ "$(curl -sS "$MOCK/stats" | jq -r .calls)" = "1" ] || fail "grid calls $(curl -sS "$MOCK/stats" | jq -r .calls)"
[ "$(curl -sS "$MOCK/stats" | jq -r .wh)" = "-2000" ] || fail "grid wh $(curl -sS "$MOCK/stats" | jq -r .wh)"
[ "$(curl -sS "$MOCK/stats" | jq -r .cents)" = "60" ] || fail "grid cents $(curl -sS "$MOCK/stats" | jq -r .cents)"

say "the settlement CSV downloads from S3 with its declared type"
CSV=/tmp/arcod-087-settlement.csv
HDR=$(curl -sS -D /tmp/arcod-087-csv.h -o "$CSV" -w "%{http_code}" "$BASE/v1/settlements/$SET/csv" -H "authorization: Bearer $OPS")
[ "$HDR" = "200" ] || fail "csv answered $HDR: $(cat "$CSV")"
grep -qi 'text/csv' /tmp/arcod-087-csv.h || fail "csv content-type: $(cat /tmp/arcod-087-csv.h)"
grep -q 'meteredKwh' "$CSV" || fail "csv header: $(cat "$CSV")"
grep -q ',60' "$CSV" || fail "csv amount: $(cat "$CSV")"

say "the operator got the settlement letter"
for _ in $(seq 1 60); do
  [ "$(mail_count 'Settlement')" = "1" ] && break
  sleep 1
done
[ "$(mail_count 'Settlement')" = "1" ] || fail "settlement mail count $(mail_count 'Settlement')"

say "a second site cannot ack the first site's command"
STATUS=$(post /v1/sites "$OPS" '{"code":"load-2","name":"Load Two","kind":"load","capacityKw":60,"tariffCentsPerKwh":18,"ownerEmail":"load@vpp.test"}')
[ "$STATUS" = "201" ] || fail "second site answered $STATUS"
SITE2="$(J .site.id)"
KEY2="$(J .siteKey)"
STATUS=$(post "/v1/sites/$SITE2/dispatch" "$OPS" '{"targetKw":15,"minutes":10}')
[ "$STATUS" = "202" ] || fail "dispatch answered $STATUS: $(cat "$BODY")"
CMD="$(J .id)"
STATUS=$(post_key "/v1/commands/$CMD/ack" "$KEY1" '{"note":"wrong site"}')
[ "$STATUS" = "404" ] || fail "foreign ack answered $STATUS, expected 404"

say "the right agent acks, the command reaches acked"
STATUS=$(post_key "/v1/commands/$CMD/ack" "$KEY2" '{"note":"applied"}')
[ "$STATUS" = "200" ] || fail "ack answered $STATUS: $(cat "$BODY")"
[ "$(J .phase)" = "acked" ] || fail "ack phase $(J .phase)"
[ "$(J .note)" = "applied" ] || fail "ack note $(J .note)"

say "an unacked command expires on its delayed guard"
STATUS=$(post "/v1/sites/$SITE1/dispatch" "$OPS" '{"targetKw":-40,"minutes":30}')
[ "$STATUS" = "202" ] || fail "dispatch answered $STATUS"
SLOW="$(J .id)"
wait_command "$SLOW" expired
echo "command $SLOW expired"

say "the live board only lets an operator in, and carries the dispatch event"
ws_board

say "node reads the clickhouse row go appended"
STATUS=$(get /v1/board "$OPS")
[ "$STATUS" = "200" ] || fail "board answered $STATUS"
[ "$(J .sites)" = "2" ] || fail "board sites $(J .sites)"
[ "$(J .settled)" = "1" ] || fail "board settled $(J .settled)"
[ "$(J .meteredWh)" = "3000" ] || fail "board meteredWh $(J .meteredWh), expected 3000"
[ "$(J .openWindows)" = "0" ] || fail "board openWindows $(J .openWindows)"

say "PASS: 3 runtimes, 7 systems, 4 jobs; go meters, python settles, node books, the board is live"
