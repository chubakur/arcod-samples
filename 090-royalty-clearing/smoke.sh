#!/usr/bin/env bash
# 090-royalty-clearing: a distributor uploads a usage CSV, the Go guard
# validates it against the frozen rate card, Python splits the money into
# writer/publisher statements, Node records and mails them, the society mock
# receives the period and ClickHouse keeps the metric rows.
# Seven systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the collection-society mock (its own compose container).
set -euo pipefail
cd "$(dirname "$0")"

PORT=8097
GUARD_PORT=8098
SETTLER_PORT=8099
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-090-body.json
LOG=/tmp/arcod-090.log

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
post_anon() { local d="$2"; [ -n "$d" ] || d='{}'; curl -sS -o "$BODY" -w '%{http_code}' -X POST "$BASE$1" -H "content-type: application/json" --data-binary "$d"; }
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
wait_state() {
  local batch="$1" want="$2" who="$3" state=""
  for _ in $(seq 1 180); do
    get "/v1/batches/$batch" "$who" >/dev/null 2>&1 || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "$want" ] && { printf '%s' "$state"; return 0; }
    sleep 1
  done
  cat "$BODY" >&2 || true
  fail "batch $batch never became $want"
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
cp compose.override.yml .arcod/build/docker-compose.override.yml

say "run (Api 8097, UsageGuard 8098, Settler 8099)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$GUARD_PORT/v1/ping" "usage guard (go)"
wait_health "http://localhost:$SETTLER_PORT/v1/ping" "settler (python)"

L="$(token label1)"
D="$(token dist1)"
A="$(token acct1)"
[ -n "$L" ] && [ -n "$D" ] && [ -n "$A" ] || fail "keycloak tokens"

say "auth boundaries"
[ "$(get_anon /v1/board)" = "401" ] || fail "anonymous board must be 401"
[ "$(post /v1/batches "$L" '{}')" = "403" ] || fail "label must not upload usage"

say "register two works"
code="$(post /v1/works "$L" '{"isrc":"USRC17607839","title":"Neon Harbour","writer":"Ann Writer","writerEmail":"ann@writers.test","publisher":"Paper Press","publisherEmail":"pub@press.test","writerBps":6000}')"
[ "$code" = "201" ] || fail "register W1: $code"
[ "$(J .publisherBps)" = "4000" ] || fail "publisher share must be the remainder"
code="$(post /v1/works "$L" '{"isrc":"GBABC1200045","title":"Paper Moon","writer":"Bo Writer","writerEmail":"bo@writers.test","publisher":"Paper Press","publisherEmail":"pub@press.test","writerBps":5000}')"
[ "$code" = "201" ] || fail "register W2: $code"
[ "$(post /v1/works "$L" '{"isrc":"USRC17607839","title":"Neon Harbour","writer":"Ann Writer","writerEmail":"ann@writers.test","publisher":"Paper Press","publisherEmail":"pub@press.test","writerBps":6000}')" = "409" ] || fail "duplicate ISRC must be 409"
[ "$(get /v1/works/USRC17607839 "$L")" = "200" ] || fail "work lookup"
[ "$(J .writerBps)" = "6000" ] || fail "work lookup split"

say "a bad header is rejected before the settler"
CSV_BAD='isrc,plays,territory,grossCents
NOT-AN-ISRC,1200,US,24000'
B64_BAD="$(printf '%s' "$CSV_BAD" | base64)"
BODY_BAD="$(jq -n --arg p 2026-12 --arg c client-dec-bad --arg f bad.csv --arg b "$B64_BAD" '{period:$p,clientBatchId:$c,filename:$f,content:$b}')"
code="$(post /v1/batches "$D" "$BODY_BAD")"
[ "$code" = "201" ] || fail "bad batch accepted as uploaded: $code"
BAD_ID="$(J .id)"
[ "$(wait_state "$BAD_ID" rejected "$D")" = "rejected" ] || fail "bad batch not rejected"
[ "$(mail_count 'Usage batch rejected')" = "1" ] || fail "rejection mail"

say "upload the November usage"
CSV='isrc,plays,territory,grossCents
USRC17607839,1200,US,24000
GBABC1200045,800,GB,12000
ZZZZZ0000001,500,DE,5000'
B64="$(printf '%s' "$CSV" | base64)"
BODY_UP="$(jq -n --arg p 2026-11 --arg c client-nov-1 --arg f usage-nov.csv --arg b "$B64" '{period:$p,clientBatchId:$c,filename:$f,content:$b}')"
code="$(post /v1/batches "$D" "$BODY_UP")"
[ "$code" = "201" ] || fail "create batch: $code"
BATCH="$(J .id)"
code="$(post /v1/batches "$D" "$BODY_UP")"
[ "$code" = "201" ] || fail "replay create batch: $code"
[ "$(J .id)" = "$BATCH" ] || fail "clientBatchId replay must return the same batch"

say "guard -> settler -> desk"
[ "$(wait_state "$BATCH" settled "$D")" = "settled" ] || fail "batch not settled"
[ "$(J .lineCount)" = "3" ] || fail "lineCount"
[ "$(J .included)" = "2" ] || fail "included"
[ "$(J .unmatched)" = "1" ] || fail "unmatched"
[ "$(J .grossCents)" = "36000" ] || fail "gross"

say "statements"
[ "$(get '/v1/statements?period=2026-11' "$A")" = "200" ] || fail "statements list"
[ "$(jq 'length' "$BODY")" = "3" ] || fail "three payee statements (publisher aggregated)"
[ "$(jq '[.[] | select(.payee=="ann@writers.test")][0].amountCents' "$BODY")" = "14400" ] || fail "writer 60%"
[ "$(jq '[.[] | select(.payee=="bo@writers.test")][0].amountCents' "$BODY")" = "6000" ] || fail "writer 50%"
[ "$(jq '[.[] | select(.payee=="pub@press.test")][0].amountCents' "$BODY")" = "15600" ] || fail "publisher remainder"

say "CSV file"
[ "$(get '/v1/periods/2026-11/statement.csv' "$A")" = "200" ] || fail "statement csv"
grep -q 'ann@writers.test,writer,14400,1200' "$BODY" || fail "csv row"

say "society and mail"
curl -s http://localhost:9096/v1/reports -o "$BODY"
[ "$(jq '.reports | length' "$BODY")" = "1" ] || fail "one society report"
[ "$(jq '.reports[0].totalCents' "$BODY")" = "36000" ] || fail "society total"
[ "$(jq '.reports[0].statementCount' "$BODY")" = "3" ] || fail "society statements"
[ "$(mail_count 'Royalty statement 2026-11')" = "3" ] || fail "statement mails"

say "board"
[ "$(get /v1/board "$A")" = "200" ] || fail "board"
[ "$(J .works)" = "2" ] || fail "board works"
[ "$(J .batches)" = "2" ] || fail "board batches"
[ "$(J .statements)" = "3" ] || fail "board statements"
[ "$(J .totalCents)" = "36000" ] || fail "board total"
[ "$(J .metrics)" = "3" ] || fail "board metrics"
[ "$(J .plays)" = "4000" ] || fail "board plays"

say "PASS"
