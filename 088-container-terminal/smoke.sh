#!/usr/bin/env bash
# 088-container-terminal: a trucker books a gate window, the gate checks the
# truck in, Go claims a crane and records the move in ClickHouse, Python reads
# the sealed manifest, screens it at the customs gateway and writes the duty
# receipt, Node books the invoice and mails the consignee.
# Seven systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the customs gateway mock.
set -euo pipefail
cd "$(dirname "$0")"

PORT=8091
YARD_PORT=8092
CUSTOMS_PORT=8093
MOCK_PORT=9093
BASE="http://localhost:$PORT"
MOCK="http://127.0.0.1:$MOCK_PORT"
MOCKLOG=/tmp/arcod-088-mock.log
MOCK_PID=""
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-088-body.json
LOG=/tmp/arcod-088.log
RUN_PID=""
OPS=""
DRV=""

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
  local path="$1" filter="$2" want="$3" label="$4" value=""
  for _ in $(seq 1 120); do
    get "$path" "$OPS" >/dev/null 2>&1 || true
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

say "customs gateway mock on :$MOCK_PORT"
node mocks/customs.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "customs mock"

say "run --impl --port $PORT"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/v1/ping" "gate"
wait_health "http://localhost:$YARD_PORT/v1/ping" "yard (go)"
wait_health "http://localhost:$CUSTOMS_PORT/v1/ping" "customs (python)"
wait_health "$BASE/healthz" "gate healthz"

OPS="$(token ops)"
DRV="$(token driver)"
[ -n "$OPS" ] || fail "no operator token"
[ -n "$DRV" ] || fail "no trucker token"

say "an anonymous caller gets 401, not a schema"
code="$(post_anon /v1/containers '{}')"
[ "$code" = "401" ] || fail "anonymous register: $code"
[ "$(J '.error')" = "Unauthorized" ] || fail "anonymous body: $(cat "$BODY")"

say "operator registers a 40ft box; the manifest is sealed into S3"
code="$(post /v1/containers "$OPS" '{"code":"MSCU1234567","size":40,"weightKg":26000,"shipper":"Baltic Foods","consigneeEmail":"warehouse@baltic.test","declaredValueCents":450000,"manifest":"{\"hsCode\":\"0901\",\"goods\":\"green coffee\"}"}')"
[ "$code" = "201" ] || fail "register: $code $(cat "$BODY")"
C1="$(J '.id')"
[ "$(J '.state')" = "registered" ] || fail "state: $(cat "$BODY")"

say "a repeated code is 409"
code="$(post /v1/containers "$OPS" '{"code":"MSCU1234567","size":40,"weightKg":26000,"shipper":"Baltic Foods","consigneeEmail":"warehouse@baltic.test","declaredValueCents":450000,"manifest":"{\"hsCode\":\"0901\",\"goods\":\"green coffee\"}"}')"
[ "$code" = "409" ] || fail "duplicate code: $code $(cat "$BODY")"

say "a malformed box is 400"
code="$(post /v1/containers "$OPS" '{"code":"MSCU1234567","size":53,"weightKg":1,"shipper":"x","consigneeEmail":"x@y.test","declaredValueCents":1,"manifest":"{\"hsCode\":\"1\",\"goods\":\"x\"}"}')"
[ "$code" = "400" ] || fail "bad size: $code $(cat "$BODY")"

say "the trucker books gate north, hour 9"
code="$(post /v1/slots "$DRV" "{\"containerId\":\"$C1\",\"day\":\"2026-12-12\",\"hour\":9,\"gate\":\"north\",\"truckPlate\":\"tr 4471\"}")"
[ "$code" = "201" ] || fail "book: $code $(cat "$BODY")"
S1="$(J '.id')"

say "the same gate window is 409"
code="$(post /v1/slots "$DRV" "{\"containerId\":\"$C1\",\"day\":\"2026-12-12\",\"hour\":9,\"gate\":\"north\",\"truckPlate\":\"tr 9999\"}")"
[ "$code" = "409" ] || fail "duplicate slot: $code $(cat "$BODY")"

say "the truck arrives; the gate hands the box to the yard"
code="$(post "/v1/slots/$S1/arrive" "$DRV" '{}')"
[ "$code" = "201" ] || fail "arrive: $code $(cat "$BODY")"
[ "$(J '.state')" = "gate_in" ] || fail "arrive body: $(cat "$BODY")"
code="$(post "/v1/slots/$S1/arrive" "$DRV" '{}')"
[ "$code" = "409" ] || fail "second arrive: $code"

say "Go claims a crane and places the 26 t box in block B"
block="$(wait_field "/v1/containers/$C1" '.block' 'B' 'block')"
[ "$block" = "B" ] || fail "block: $block"
crane="$(J '.crane')"
case "$crane" in crane-B-*) ;; *) fail "crane: $crane" ;; esac
[ "$(J '.state')" = "yard" ] || fail "state after placement: $(cat "$BODY")"

say "a box outside the yard cannot be declared twice"
code="$(post "/v1/containers/$C1/declare" "$OPS" '{}')"
[ "$code" = "201" ] || fail "declare: $code $(cat "$BODY")"
code="$(post "/v1/containers/$C1/declare" "$OPS" '{}')"
[ "$code" = "409" ] || fail "second declare: $code"

say "Python reads the manifest, the gateway releases, Node books the invoice"
released="$(wait_field "/v1/containers/$C1" '.customs' 'released' 'customs')"
[ "$released" = "released" ] || fail "customs: $released"
get "/v1/containers/$C1" "$OPS" >/dev/null
INV="$(J '.invoiceId')"
[ -n "$INV" ] && [ "$INV" != "null" ] || fail "no invoice"

say "the invoice carries duty + handling; the file is the duty receipt"
code="$(get "/v1/invoices/$INV" "$OPS")"
[ "$code" = "200" ] || fail "invoice: $code"
[ "$(J '.dutyCents')" = "22500" ] || fail "duty: $(cat "$BODY")"
[ "$(J '.handlingCents')" = "18000" ] || fail "handling: $(cat "$BODY")"
[ "$(J '.totalCents')" = "40500" ] || fail "total: $(cat "$BODY")"
REF="$(J '.reference')"
[ "$REF" = "CUS-0001" ] || fail "reference: $REF"
code="$(get "/v1/invoices/$INV/file" "$OPS")"
[ "$code" = "200" ] || fail "csv: $code"
grep -q "MSCU1234567,0901" "$BODY" || fail "csv body: $(cat "$BODY")"
grep -q "22500" "$BODY" || fail "csv duty: $(cat "$BODY")"

say "the consignee gets one letter"
count="$(mail_count 'MSCU1234567')"
[ "$count" = "1" ] || fail "mail count: $count"

say "a box the desk denies is a hold, not an invoice"
code="$(post /v1/containers "$OPS" '{"code":"TGHU7654321","size":20,"weightKg":18000,"shipper":"Nordic Parts","consigneeEmail":"desk@nordic.test","declaredValueCents":120000,"manifest":"{\"hsCode\":\"9999\",\"goods\":\"restricted\"}"}')"
[ "$code" = "201" ] || fail "register 2: $code $(cat "$BODY")"
C2="$(J '.id')"
code="$(post /v1/slots "$DRV" "{\"containerId\":\"$C2\",\"day\":\"2026-12-12\",\"hour\":10,\"gate\":\"south\",\"truckPlate\":\"tr 1180\"}")"
[ "$code" = "201" ] || fail "book 2: $code"
S2="$(J '.id')"
code="$(post "/v1/slots/$S2/arrive" "$DRV" '{}')"
[ "$code" = "201" ] || fail "arrive 2: $code"
block2="$(wait_field "/v1/containers/$C2" '.block' 'A' 'block 2')"
[ "$block2" = "A" ] || fail "block 2: $block2"
code="$(post "/v1/containers/$C2/declare" "$OPS" '{}')"
[ "$code" = "201" ] || fail "declare 2: $code"
customs2="$(wait_field "/v1/containers/$C2" '.customs' 'hold' 'customs 2')"
[ "$customs2" = "hold" ] || fail "customs 2: $customs2"
get "/v1/containers/$C2" "$OPS" >/dev/null
[ "$(J '.invoiceId')" = "" ] || fail "held box has an invoice: $(cat "$BODY")"
count="$(mail_count 'TGHU7654321')"
[ "$count" = "0" ] || fail "held box got a letter: $count"

say "the board: SQL states, ClickHouse moves, SQL money"
code="$(get /v1/board "$OPS")"
[ "$code" = "200" ] || fail "board: $code $(cat "$BODY")"
[ "$(J '.containers')" = "2" ] || fail "board containers: $(cat "$BODY")"
[ "$(J '.inYard')" = "2" ] || fail "board yard: $(cat "$BODY")"
[ "$(J '.cleared')" = "1" ] || fail "board cleared: $(cat "$BODY")"
[ "$(J '.moves')" = "2" ] || fail "board moves: $(cat "$BODY")"
[ "$(J '.billedCents')" = "40500" ] || fail "board money: $(cat "$BODY")"

code="$(get /v1/board "$DRV")"
[ "$code" = "403" ] || fail "trucker board: $code"

printf "\nPASS: two boxes in, one duty invoice, one hold; seven systems, three runtimes.\n"
