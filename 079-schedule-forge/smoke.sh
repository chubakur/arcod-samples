#!/usr/bin/env bash
# 079-schedule-forge: a cron control plane with a Go planner/collector and a
# Python analyst. Six systems: Postgres, Redis, MinIO/S3, Keycloak, Mailpit and
# the delivery gateway mock. Ends with PASS.
#
# The smoke proves: the self-rescheduling tick starts a run, the Go planner
# splits five lines into three batches, one batch gets a 503 and is retried
# through a delayed message, the collector closes the run once, Python writes
# the report, a paused schedule stops firing, a manual run still works, a dead
# gateway fails the run and mails the owner, and cron nextAt lands on a minute.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8097
PLANNER_PORT=8098
ANALYST_PORT=8099
MOCK_PORT=8094
BASE="http://localhost:$PORT"
PLANNER_BASE="http://localhost:$PLANNER_PORT"
ANALYST_BASE="http://localhost:$ANALYST_PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-079-body.json
MOCK_JS=/tmp/arcod-079-mock-$$.cjs
LOG=/tmp/arcod-079.log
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
payload() {
  jq -n --arg name "$1" --arg rule "$2" --arg channel "$3" --rawfile content "$4" \
    --argjson batchSize "$5" --argjson maxAttempts "$6" \
    '{name:$name,rule:$rule,channel:$channel,content:$content,batchSize:$batchSize,maxAttempts:$maxAttempts}'
}
post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" -d "$3"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }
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
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 220 >&2 || true
    tail -80 "$LOG" >&2 || true
  fi
  [ -n "$RUN_PID" ] && kill "$RUN_PID" >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

cat > "$MOCK_JS" <<'JS'
const http = require('http');
const calls = new Map();
let total = 0;
const server = http.createServer((req, res) => {
  if (req.url === '/healthz') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true, calls: total }));
    return;
  }
  if (req.url === '/stats') {
    const rows = [...calls.entries()].map(([key, n]) => ({ key, calls: n }));
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ total, rows }));
    return;
  }
  if (req.url === '/v1/deliver' && req.method === 'POST') {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      let message = {};
      try { message = JSON.parse(body || '{}'); } catch (err) { message = {}; }
      const key = String(message.runId) + ':' + String(message.index);
      const n = (calls.get(key) || 0) + 1;
      calls.set(key, n);
      total += 1;
      if (message.channel === 'down') {
        res.writeHead(500, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'gateway_down', calls: n }));
        return;
      }
      if (message.channel === 'flaky' && Number(message.index) === 0 && Number(message.attempt) === 1) {
        res.writeHead(503, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'temporary', calls: n }));
        return;
      }
      res.writeHead(202, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ accepted: true, calls: n }));
    });
    return;
  }
  res.writeHead(404, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ error: 'not found' }));
});
server.listen(Number(process.env.MOCK_PORT || 8094), '0.0.0.0');
JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-079-mock.log 2>&1 &
MOCK_PID=$!
sleep 1
curl -fsS "$MOCK/healthz" >/dev/null || fail "gateway mock did not start"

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
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "$PLANNER_BASE/v1/ping" "go planner"
wait_health "$ANALYST_BASE/v1/ping" "python analyst"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + gateway"

ANN="$(token ann)"
BEN="$(token ben)"
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "anonymous create is 401, invalid batching is 400"
STATUS=$(post /v1/schedules none '{}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS"
STATUS=$(post /v1/schedules "$ANN" '{"name":"x","rule":"@every 4s","channel":"flaky","content":"a","batchSize":0,"maxAttempts":1}')
[ "$STATUS" = "400" ] || fail "batchSize 0 answered $STATUS"
echo "401 and 400"

say "create a flaky schedule: 5 lines, batches of 2"
DS=/tmp/arcod-079-dataset.txt
printf 'line-01 payload for the customer\nline-02 payload for the customer\nline-03 payload for the customer\nline-04 payload for the customer\nline-05 payload for the customer\n' > "$DS"
PAYLOAD=$(payload "nightly-ledger" "@every 4s" "flaky" "$DS" 2 3)
STATUS=$(post /v1/schedules "$ANN" "$PAYLOAD")
[ "$STATUS" = "201" ] || fail "createSchedule answered $STATUS: $(cat "$BODY")"
SCHED="$(J .id)"
[ -n "$SCHED" ] && [ "$SCHED" != "null" ] || fail "no schedule id"
echo "schedule $SCHED"

say "wait for the clock, three batches and one delayed retry"
RUN=""
for _ in $(seq 1 90); do
  STATUS=$(get "/v1/runs?scheduleId=$SCHED" "$ANN")
  [ "$STATUS" = "200" ] || fail "listRuns answered $STATUS"
  RUN="$(jq -r '[.[] | select(.phase == "delivered" and .batchCount == 3)][0].id // empty' "$BODY")"
  [ -n "$RUN" ] && break
  FAILED_NOW="$(jq -r '[.[] | select(.phase == "failed")] | length' "$BODY")"
  [ "$FAILED_NOW" != "0" ] && fail "a flaky run failed"
  sleep 1
done
[ -n "$RUN" ] || fail "no delivered run with three batches"
STATUS=$(get "/v1/runs/$RUN" "$ANN")
[ "$STATUS" = "200" ] || fail "getRun answered $STATUS"
OK=$(J .okBatches)
FAILED=$(J .failedBatches)
ATTEMPTS=$(J .attempts)
[ "$OK" = "3" ] || fail "okBatches $OK"
[ "$FAILED" = "0" ] || fail "failedBatches $FAILED"
[ "$ATTEMPTS" -ge 4 ] || fail "expected a retry, attempts=$ATTEMPTS"
echo "delivered: 3 batches, $ATTEMPTS attempts (one 503 retried)"

say "python report from the S3 summary"
REPORT_KEY=$(J .reportKey)
[ -n "$REPORT_KEY" ] && [ "$REPORT_KEY" != "null" ] || fail "no report key"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$BASE/v1/runs/$RUN/report" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "report download answered $STATUS"
[ "$(J .qualityPct)" = "100" ] || fail "report quality is $(J .qualityPct)"
[ "$(J .retryOverhead)" -ge 1 ] || fail "report retry overhead is $(J .retryOverhead)"
[ "$(J .batchBytesP95)" -gt 0 ] || fail "report p95 is $(J .batchBytesP95)"
RETRY_OVERHEAD=$(J .retryOverhead)
P95=$(J .batchBytesP95)
echo "report: quality=100 retryOverhead=$RETRY_OVERHEAD p95=$P95"

say "the clock fires again; pause stops it"
SECOND=""
for _ in $(seq 1 40); do
  STATUS=$(get "/v1/runs?scheduleId=$SCHED" "$ANN")
  COUNT=$(jq 'length' "$BODY")
  [ "$COUNT" -ge 2 ] && { SECOND="$(jq -r '.[0].id' "$BODY")"; break; }
  sleep 1
done
[ -n "$SECOND" ] || fail "the clock did not start a second run"
STATUS=$(post "/v1/schedules/$SCHED/pause" "$ANN" '{}')
[ "$STATUS" = "200" ] || fail "pause answered $STATUS"
sleep 1
STATUS=$(get "/v1/schedules/$SCHED" "$ANN")
FROZEN=$(J .runCount)
sleep 6
STATUS=$(get "/v1/schedules/$SCHED" "$ANN")
AFTER=$(J .runCount)
[ "$FROZEN" = "$AFTER" ] || fail "paused schedule still fired: $FROZEN -> $AFTER"
echo "paused at runCount=$FROZEN, unchanged after 6s"

say "manual trigger works while paused"
BEFORE=$(J .runCount)
STATUS=$(post "/v1/schedules/$SCHED/trigger" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "manual trigger answered $STATUS: $(cat "$BODY")"
MANUAL="$(J .id)"
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/runs/$MANUAL" "$ANN")
  [ "$STATUS" = "200" ] || fail "manual run answered $STATUS"
  [ "$(J .phase)" = "delivered" ] && break
  [ "$(J .phase)" = "failed" ] && fail "manual run failed"
  sleep 1
done
[ "$(J .phase)" = "delivered" ] || fail "manual run stayed $(J .phase)"
STATUS=$(get "/v1/schedules/$SCHED" "$ANN")
[ "$(J .runCount)" -gt "$BEFORE" ] || fail "manual run did not move runCount"
echo "manual run $MANUAL delivered"

say "a dead gateway fails the run and mails the owner"
DOWN_FILE=/tmp/arcod-079-down.txt
printf 'a\nb\nc\n' > "$DOWN_FILE"
DOWN_PAYLOAD=$(payload "dead-channel" "0 0 1 1 *" "down" "$DOWN_FILE" 2 1)
STATUS=$(post /v1/schedules "$ANN" "$DOWN_PAYLOAD")
[ "$STATUS" = "201" ] || fail "down schedule answered $STATUS: $(cat "$BODY")"
DOWN="$(J .id)"
FAILED_RUN=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/runs?scheduleId=$DOWN" "$ANN")
  FAILED_RUN="$(jq -r '[.[] | select(.phase == "failed")][0].id // empty' "$BODY")"
  [ -n "$FAILED_RUN" ] && break
  sleep 1
done
[ -n "$FAILED_RUN" ] || fail "the down channel never failed"
STATUS=$(get "/v1/runs/$FAILED_RUN" "$ANN")
[ "$(J .failedBatches)" -ge 1 ] || fail "failedBatches is $(J .failedBatches)"
FAILED_BATCHES=$(J .failedBatches)
BATCH_TOTAL=$(J .batchCount)
echo "run $FAILED_RUN: $FAILED_BATCHES of $BATCH_TOTAL batches failed"
MAIL_COUNT="$(mail_api /api/v1/messages | jq -r '.total // (.messages | length) // 0')"
[ "$MAIL_COUNT" -ge 2 ] || fail "mailpit messages: $MAIL_COUNT"
echo "messages: $MAIL_COUNT"

say "a five-field cron advances nextAt to a real minute"
CRON_FILE=/tmp/arcod-079-cron.txt
printf 'cron-1\ncron-2\n' > "$CRON_FILE"
CRON_PAYLOAD=$(payload "every-five" "*/5 * * * *" "steady" "$CRON_FILE" 5 2)
STATUS=$(post /v1/schedules "$ANN" "$CRON_PAYLOAD")
[ "$STATUS" = "201" ] || fail "cron schedule answered $STATUS: $(cat "$BODY")"
CRON="$(J .id)"
sleep 5
STATUS=$(get "/v1/schedules/$CRON" "$ANN")
NEXT_AT="$(J .nextAt)"
node -e '
const at = new Date(process.argv[1]);
if (!(at > new Date())) { console.error("nextAt is not in the future: " + process.argv[1]); process.exit(1); }
if (at.getUTCSeconds() !== 0 || at.getUTCMinutes() % 5 !== 0) { console.error("not a 5-minute boundary: " + process.argv[1]); process.exit(1); }
' "$NEXT_AT" || fail "cron nextAt is $NEXT_AT"
echo "cron nextAt=$NEXT_AT"
post "/v1/schedules/$CRON/pause" "$ANN" '{}' >/dev/null

say "stats"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .schedules)" -ge 3 ] || fail "stats schedules $(J .schedules)"
[ "$(J .runs)" -ge 4 ] || fail "stats runs $(J .runs)"
[ "$(J .delivered)" -ge 3 ] || fail "stats delivered $(J .delivered)"
[ "$(J .failed)" -ge 1 ] || fail "stats failed $(J .failed)"
[ "$(J .retriedBatches)" -ge 1 ] || fail "stats retriedBatches $(J .retriedBatches)"
S=$(J .schedules); R=$(J .runs); D=$(J .delivered); F=$(J .failed); RB=$(J .retriedBatches); Q=$(J .qualityPct)
echo "schedules=$S runs=$R delivered=$D failed=$F retried=$RB quality=$Q%"

say "ownership and 404"
STATUS=$(get "/v1/runs/$RUN" "$BEN")
[ "$STATUS" = "403" ] || fail "ben reading ann's run answered $STATUS"
STATUS=$(get "/v1/runs/00000000-0000-0000-0000-000000000000" "$ANN")
[ "$STATUS" = "404" ] || fail "unknown run answered $STATUS"
echo "403 and 404"

say "PASS: 3 runtimes, 6 systems, 7 jobs, cron clock, delayed retry and report"
