#!/usr/bin/env bash
# 089-ticketing: a buyer holds a seat, the cash desk charges the acquirer,
# Python renders the ticket into S3, Node mails it, the Go turnstile admits it
# exactly once and ClickHouse records the entry.
# Seven systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the payment gateway mock.
set -euo pipefail
cd "$(dirname "$0")"

PORT=8094
MILL_PORT=8095
GATE_PORT=8096
MOCK_PORT=9094
BASE="http://localhost:$PORT"
MOCK="http://127.0.0.1:$MOCK_PORT"
MOCKLOG=/tmp/arcod-089-mock.log
MOCK_PID=""
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-089-body.json
LOG=/tmp/arcod-089.log
RUN_PID=""
OPS=""
BUYER=""
BUYER2=""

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
post() { local data="$3"; [ -n "$data" ] || data='{}'; curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" --data-binary "$data"; }
post_anon() { local d="$2"; [ -n "$d" ] || d='{}'; curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" --data-binary "$d"; }
post_url() { local url="$1" data="$2"; curl -sS -o "$BODY" -w "%{http_code}" -X POST "$url" -H "content-type: application/json" --data-binary "$data"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- \
    "http://127.0.0.1:8025/api/v1/messages?limit=100" | jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
}
wait_health() {
  local url="$1" label="$2" code=""
  for _ in $(seq 1 300); do
    code="$(curl -s -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true)"
    [ "$code" = "200" ] && return 0
    sleep 1
  done
  tail -160 "$LOG" >&2 || true
  fail "$label did not start"
}
wait_field() {
  local path="$1" filter="$2" want="$3" label="$4" who="$5" value=""
  for _ in $(seq 1 120); do
    get "$path" "$who" >/dev/null 2>&1 || true
    value="$(J "$filter" 2>/dev/null || true)"
    if [ "$value" = "$want" ]; then printf '%s' "$value"; return 0; fi
    sleep 1
  done
  cat "$BODY" >&2 || true
  fail "$label never settled"
}
cleanup() {
  [ -n "$RUN_PID" ] && kill "$RUN_PID" 2>/dev/null || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2; exit 1' ERR

say "clean state: containers and .arcod"
docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
rm -rf .arcod

say "check"
arcod_run check .

say "build --impl (node + go + python)"
arcod_run build --impl >/dev/null

say "payment gateway mock on :$MOCK_PORT"
node mocks/payments.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "payments mock"

say "run --impl --port $PORT"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/v1/ping" "event desk"
wait_health "http://localhost:$MILL_PORT/v1/ping" "ticket mill (python)"
wait_health "http://localhost:$GATE_PORT/v1/ping" "turnstile (go)"
wait_health "$BASE/healthz" "event desk healthz"

OPS="$(token ops)"
BUYER="$(token buyer)"
BUYER2="$(token buyer2)"
[ -n "$OPS" ] || fail "no operator token"
[ -n "$BUYER" ] || fail "no buyer token"
[ -n "$BUYER2" ] || fail "no second buyer token"

say "an anonymous caller gets 401, not a schema"
code="$(post_anon /v1/holds '{"eventId":"x","seatId":"y"}')"
[ "$code" = "401" ] || fail "anonymous hold: $code"
[ "$(J '.error')" = "Unauthorized" ] || fail "anonymous body: $(cat "$BODY")"

say "operator opens a three-seat show"
code="$(post /v1/events "$OPS" '{"name":"Night Signals","venue":"Hall 7","startsAt":"2026-12-20T19:00:00Z","priceCents":5000,"seatCount":3}')"
[ "$code" = "201" ] || fail "create event: $code $(cat "$BODY")"
E1="$(J '.id')"
[ "$(J '.seatCount')" = "3" ] || fail "event body: $(cat "$BODY")"

say "the same show name is 409, a malformed hall is 400"
code="$(post /v1/events "$OPS" '{"name":"Night Signals","venue":"Hall 7","startsAt":"2026-12-20T19:00:00Z","priceCents":5000,"seatCount":3}')"
[ "$code" = "409" ] || fail "duplicate event: $code $(cat "$BODY")"
code="$(post /v1/events "$OPS" '{"name":"Empty Hall","venue":"Hall 8","startsAt":"2026-12-20T19:00:00Z","priceCents":5000,"seatCount":0}')"
[ "$code" = "400" ] || fail "empty hall: $code $(cat "$BODY")"

say "the public seat map has A1..A3"
code="$(get "/v1/events/$E1/seats" "$BUYER")"
[ "$code" = "200" ] || fail "seats: $code"
[ "$(J 'length')" = "3" ] || fail "seat count: $(cat "$BODY")"
A1="$(J '.[] | select(.label == "A1") | .id')"
A2="$(J '.[] | select(.label == "A2") | .id')"
A3="$(J '.[] | select(.label == "A3") | .id')"
[ -n "$A1" ] && [ -n "$A2" ] && [ -n "$A3" ] || fail "seat map: $(cat "$BODY")"

say "buyer holds A1; a second buyer is 409"
code="$(post /v1/holds "$BUYER" "{\"eventId\":\"$E1\",\"seatId\":\"$A1\"}")"
[ "$code" = "201" ] || fail "hold A1: $code $(cat "$BODY")"
H1="$(J '.holdId')"
[ "$(J '.seatLabel')" = "A1" ] || fail "hold body: $(cat "$BODY")"
code="$(post /v1/holds "$BUYER2" "{\"eventId\":\"$E1\",\"seatId\":\"$A1\"}")"
[ "$code" = "409" ] || fail "second hold A1: $code $(cat "$BODY")"

say "two buyers race for A3: the SET NX gives exactly one hold"
post /v1/holds "$BUYER" "{\"eventId\":\"$E1\",\"seatId\":\"$A3\"}" >/tmp/arcod-089-race-a.code &
P1=$!
post /v1/holds "$BUYER2" "{\"eventId\":\"$E1\",\"seatId\":\"$A3\"}" >/tmp/arcod-089-race-b.code &
P2=$!
wait "$P1" "$P2"
RACE="$( { cat /tmp/arcod-089-race-a.code; echo; cat /tmp/arcod-089-race-b.code; echo; } | sort | tr '\n' ' ')"
[ "$RACE" = "201 409 " ] || fail "race result: $RACE"

say "the card is charged and the seat is sold"
code="$(post /v1/orders "$BUYER" "{\"eventId\":\"$E1\",\"seatId\":\"$A1\",\"holdId\":\"$H1\",\"methodToken\":\"card-ok\"}")"
[ "$code" = "201" ] || fail "checkout: $code $(cat "$BODY")"
[ "$(J '.state')" = "paid" ] || fail "checkout body: $(cat "$BODY")"
O1="$(J '.orderId')"
T1="$(J '.ticketId')"
[ "$(J '.amountCents')" = "5000" ] || fail "amount: $(cat "$BODY")"

say "Python renders the ticket; Node records it and mails the buyer"
K1="$(wait_field "/v1/orders/$O1" '.ticketKey' "tickets/$T1.txt" 'ticket key' "$BUYER")"
[ -n "$K1" ] || fail "no ticket key"
code="$(get "/v1/tickets/$T1/file" "$BUYER")"
[ "$code" = "200" ] || fail "ticket file: $code"
grep -q "TICKET $T1" "$BODY" || fail "ticket body: $(cat "$BODY")"
grep -q "SEAT A1" "$BODY" || fail "ticket seat: $(cat "$BODY")"
count="$(mail_count 'Your ticket A1')"
[ "$count" = "1" ] || fail "mail count A1: $count"

say "the Go turnstile admits the ticket once"
code="$(post_url "http://localhost:$GATE_PORT/v1/tickets/$T1/scan" "{\"key\":\"$K1\"}")"
[ "$code" = "200" ] || fail "scan: $code $(cat "$BODY")"
[ "$(J '.ok')" = "true" ] || fail "scan body: $(cat "$BODY")"
[ "$(J '.seatLabel')" = "A1" ] || fail "scan seat: $(cat "$BODY")"
code="$(post_url "http://localhost:$GATE_PORT/v1/tickets/$T1/scan" "{\"key\":\"$K1\"}")"
[ "$code" = "409" ] || fail "second scan: $code $(cat "$BODY")"
[ "$(J '.error')" = "Conflict" ] || fail "second scan body: $(cat "$BODY")"

say "a declined card is 402 and keeps the hold"
code="$(post /v1/holds "$BUYER2" "{\"eventId\":\"$E1\",\"seatId\":\"$A2\"}")"
[ "$code" = "201" ] || fail "hold A2: $code $(cat "$BODY")"
H2="$(J '.holdId')"
code="$(post /v1/orders "$BUYER2" "{\"eventId\":\"$E1\",\"seatId\":\"$A2\",\"holdId\":\"$H2\",\"methodToken\":\"declined\"}")"
[ "$code" = "402" ] || fail "declined: $code $(cat "$BODY")"
[ "$(J '.error')" = "PaymentDeclined" ] || fail "declined body: $(cat "$BODY")"
code="$(get "/v1/events/$E1/seats" "$BUYER2")"
[ "$(J '.[] | select(.id == "'"$A2"'") | .state')" = "free" ] || fail "declined seat: $(cat "$BODY")"

say "the same hold retries with a good card"
code="$(post /v1/orders "$BUYER2" "{\"eventId\":\"$E1\",\"seatId\":\"$A2\",\"holdId\":\"$H2\",\"methodToken\":\"card-ok\"}")"
[ "$code" = "201" ] || fail "retry: $code $(cat "$BODY")"
O2="$(J '.orderId')"
T2="$(J '.ticketId')"
K2="$(wait_field "/v1/orders/$O2" '.ticketKey' "tickets/$T2.txt" 'ticket key 2' "$BUYER2")"
code="$(post_url "http://localhost:$GATE_PORT/v1/tickets/$T2/scan" "{\"key\":\"$K2\"}")"
[ "$code" = "200" ] || fail "scan 2: $code $(cat "$BODY")"
count="$(mail_count 'Your ticket A2')"
[ "$count" = "1" ] || fail "mail count A2: $count"

say "the board: SQL seats and money, ClickHouse admissions"
code="$(get /v1/board "$OPS")"
[ "$code" = "200" ] || fail "board: $code $(cat "$BODY")"
[ "$(J '.events')" = "1" ] || fail "board events: $(cat "$BODY")"
[ "$(J '.seats')" = "3" ] || fail "board seats: $(cat "$BODY")"
[ "$(J '.sold')" = "2" ] || fail "board sold: $(cat "$BODY")"
[ "$(J '.orders')" = "2" ] || fail "board orders: $(cat "$BODY")"
[ "$(J '.ticketed')" = "2" ] || fail "board ticketed: $(cat "$BODY")"
[ "$(J '.entries')" = "2" ] || fail "board entries: $(cat "$BODY")"
[ "$(J '.revenueCents')" = "10000" ] || fail "board revenue: $(cat "$BODY")"

code="$(get /v1/board "$BUYER")"
[ "$code" = "403" ] || fail "buyer board: $code"

say "the acquirer saw two approved charges and one decline"
STATS="$(curl -sS "$MOCK/stats")"
[ "$(printf '%s' "$STATS" | jq -r '.approved')" = "2" ] || fail "mock approved: $STATS"
[ "$(printf '%s' "$STATS" | jq -r '.declined')" = "1" ] || fail "mock declined: $STATS"
[ "$(printf '%s' "$STATS" | jq -r '.chargedCents')" = "10000" ] || fail "mock charged: $STATS"

printf "\nPASS: three runtimes, seven systems, two tickets admitted once, one decline retried.\n"
