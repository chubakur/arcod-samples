#!/usr/bin/env bash
# 077-factory-oee: work orders, machine runs, counter batches, SPC quality and
# OEE. PostgreSQL, Redis, MinIO/S3, ClickHouse, Keycloak, Mailpit and an ERP
# material mock. Node door, Go edge reader, Python quality engineer.
#
# Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8096
QUALITY_PORT=8098
ERP_PORT=9098
BASE="http://127.0.0.1:$PORT"
QUALITY_BASE="http://127.0.0.1:$QUALITY_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-077-body.json
MAIL=/tmp/arcod-077-mail.json
MOCKLOG=/tmp/arcod-077-mock.log
LOG=/tmp/arcod-077.log
BATCH=/tmp/arcod-077-batch.ndjson
PAYLOAD=/tmp/arcod-077-payload.json
MOCK_PID=""
RUN_PID=""
PERIOD="$(date +%Y-%m)"

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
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
post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" -d "$3"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }
cleanup() {
  if [ -n "$RUN_PID" ]; then kill "$RUN_PID" 2>/dev/null || true; fi
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" 2>/dev/null || true; fi
  arcod_run run --down --impl >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

# The smoke owns its database: a leftover volume from an older model would make
# the migration checksum fail before the first request.
if [ -f "$COMPOSE" ]; then
  arcod_run run --down --impl >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
fi

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
printf "%s\n" "$CHECK_OUT" | grep -q "0 error(s)" || fail "arcod check reported errors: $CHECK_OUT"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null

say "erp mock"
node mocks/erp.mjs "$ERP_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
for i in $(seq 1 30); do
  if curl -fsS "http://127.0.0.1:$ERP_PORT/health" >/dev/null 2>&1; then break; fi
  sleep 1
done

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
READY=0
for i in $(seq 1 120); do
  if curl -fsS "$BASE/v1/ping" >/dev/null 2>&1; then READY=1; break; fi
  sleep 2
done
[ "$READY" = 1 ] || fail "service never became ready: $(tail -40 "$LOG")"

say "auth before params"
ANON=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/v1/oee")
[ "$ANON" = 401 ] || fail "anonymous /v1/oee answered $ANON, expected 401"
TOKEN=$(token ann)
[ -n "$TOKEN" ] || fail "no token for ann"

say "machine"
STATUS=$(post /v1/machines "$TOKEN" '{"code":"CNC-01","name":"Mill 1","line":"L1","idealCycleMs":1200}')
[ "$STATUS" = 201 ] || fail "createMachine answered $STATUS: $(cat "$BODY")"
MACHINE=$(jq -r .id "$BODY")
STATUS=$(post /v1/machines "$TOKEN" '{"code":"CNC-01","name":"Mill again","line":"L1","idealCycleMs":1200}')
[ "$STATUS" = 409 ] || fail "duplicate machine answered $STATUS, expected 409"

say "work order through ERP"
STATUS=$(post /v1/work-orders "$TOKEN" '{"code":"WO-100","sku":"GEAR-A","targetQty":1000,"dueAt":"2026-12-20T00:00:00Z"}')
[ "$STATUS" = 201 ] || fail "createWorkOrder answered $STATUS: $(cat "$BODY")"
ORDER=$(jq -r .id "$BODY")
RES=$(jq -r .materialReservation "$BODY")
case "$RES" in MAT-*) ;; *) fail "material reservation is '$RES'";; esac

say "run and downtime"
STATUS=$(post /v1/runs "$TOKEN" "{\"workOrderId\":\"$ORDER\",\"machineId\":\"$MACHINE\",\"shift\":\"A\",\"plannedSeconds\":600}")
[ "$STATUS" = 201 ] || fail "startRun answered $STATUS: $(cat "$BODY")"
RUN=$(jq -r .id "$BODY")
STATUS=$(post "/v1/runs/$RUN/downtime" "$TOKEN" '{"reason":"tool change","minutes":2}')
[ "$STATUS" = 201 ] || fail "recordDowntime answered $STATUS: $(cat "$BODY")"
[ "$(jq -r .downtimeSeconds "$BODY")" = 120 ] || fail "manual downtime did not add 120 s"

say "counter batch in S3"
node -e "
const fs = require('fs');
const lines = [];
let t = Date.parse('2026-12-07T07:00:00Z');
let count = 0;
for (let i = 0; i < 20; i += 1) {
  lines.push(JSON.stringify({ ts: new Date(t).toISOString(), count, state: 'run' }));
  t += 2000; count += 1;
}
for (let i = 0; i < 5; i += 1) {
  lines.push(JSON.stringify({ ts: new Date(t).toISOString(), count, state: 'down' }));
  t += 2000;
}
for (let i = 0; i < 20; i += 1) {
  lines.push(JSON.stringify({ ts: new Date(t).toISOString(), count, state: 'run' }));
  t += 2000; count += 1;
}
lines.push(JSON.stringify({ ts: new Date(t).toISOString(), count: 0, state: 'run' }));
fs.writeFileSync('$BATCH', lines.join('\n') + '\n');
"
jq -n --rawfile payload "$BATCH" '{payload:$payload}' > "$PAYLOAD"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE/v1/runs/$RUN/batches" -H "content-type: application/json" -H "authorization: Bearer $TOKEN" --data-binary @"$PAYLOAD")
[ "$STATUS" = 202 ] || fail "uploadBatch answered $STATUS: $(cat "$BODY")"

GOOD=0
for i in $(seq 1 60); do
  get "/v1/runs/$RUN" "$TOKEN" >/dev/null
  GOOD=$(jq -r .goodQty "$BODY")
  [ "$GOOD" != 0 ] && break
  sleep 1
done
[ "$GOOD" = 39 ] || fail "Go batch reader wrote goodQty=$GOOD, expected 39"
DT=$(jq -r .downtimeSeconds "$BODY")
[ "$DT" = 130 ] || fail "downtime after batch is $DT, expected 130"

say "shift mail"
mail_api '/api/v1/messages?limit=20' > "$MAIL"
BATCH_MAIL=$(jq -r '[.messages[] | select(.Subject | startswith("Batch"))] | length' "$MAIL")
[ "$BATCH_MAIL" -ge 1 ] || fail "no batch mail in Mailpit"

say "quality samples"
STATUS=$(post "/v1/runs/$RUN/inspections" "$TOKEN" '{"measurements":[10.02,9.98,10.01,9.99,10.00,10.03,9.97,10.01,9.98,10.00],"usl":10.5,"lsl":9.5}')
[ "$STATUS" = 202 ] || fail "recordInspection answered $STATUS: $(cat "$BODY")"
INSP=$(jq -r .id "$BODY")
PHASE=""
for i in $(seq 1 60); do
  get "/v1/inspections/$INSP" "$TOKEN" >/dev/null
  PHASE=$(jq -r .phase "$BODY")
  [ "$PHASE" = scored ] && break
  sleep 1
done
[ "$PHASE" = scored ] || fail "inspection stayed $PHASE"
jq -e '.verdict == "capable" and .cpk > 1.33 and .sampleSize == 10 and .stdev > 0' "$BODY" >/dev/null   || fail "quality verdict is wrong: $(cat "$BODY")"
REPORT=$(jq -r .reportKey "$BODY")
case "$REPORT" in quality/*) ;; *) fail "report key is '$REPORT'";; esac

say "quality counter"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$QUALITY_BASE/v1/stats")
[ "$STATUS" = 200 ] || fail "quality stats answered $STATUS"
[ "$(jq -r .scored "$BODY")" = 1 ] || fail "quality counter is $(jq -r .scored "$BODY"), expected 1"

say "complete and OEE"
STATUS=$(post "/v1/runs/$RUN/complete" "$TOKEN" '{"goodQty":39,"scrapQty":1}')
[ "$STATUS" = 200 ] || fail "completeRun answered $STATUS: $(cat "$BODY")"
STATUS=$(post /v1/oee/rebuild "$TOKEN" "{\"period\":\"$PERIOD\"}")
[ "$STATUS" = 202 ] || fail "rebuildOee answered $STATUS: $(cat "$BODY")"

RUNS=0
for i in $(seq 1 60); do
  get "/v1/oee?period=$PERIOD" "$TOKEN" >/dev/null
  RUNS=$(jq -r .runs "$BODY")
  [ "$RUNS" != 0 ] && break
  sleep 1
done
[ "$RUNS" = 1 ] || fail "OEE runs=$RUNS, expected 1"
[ "$(jq -r .goodQty "$BODY")" = 39 ] || fail "OEE goodQty=$(jq -r .goodQty "$BODY"), expected 39"
[ "$(jq -r .scrapQty "$BODY")" = 1 ] || fail "OEE scrapQty=$(jq -r .scrapQty "$BODY"), expected 1"
OEE=$(jq -r .avgOeeBps "$BODY")
[ "$OEE" -gt 0 ] || fail "OEE is $OEE bps"

say "rebuild is idempotent"
STATUS=$(post /v1/oee/rebuild "$TOKEN" "{\"period\":\"$PERIOD\"}")
[ "$STATUS" = 202 ] || fail "second rebuild answered $STATUS"
sleep 3
get "/v1/oee?period=$PERIOD" "$TOKEN" >/dev/null
[ "$(jq -r .goodQty "$BODY")" = 39 ] || fail "second rebuild doubled the rollup"
[ "$(jq -r .runs "$BODY")" = 1 ] || fail "second rebuild changed the run count"

say "PASS"
