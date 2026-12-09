#!/usr/bin/env bash
# 084-municipal-permits: a resident files a permit, Python prices it and opens
# the invoice at the city gateway, Go inspects the evidence bytes, and Node
# issues the permit into a public registry. Six systems: PostgreSQL, Redis
# (queue + kv), MinIO/S3, Keycloak, Mailpit and the CityPay mock.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8090
FEEDESK_PORT=8091
INSPECTOR_PORT=8092
MOCK_PORT=9099
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-084-body.json
LOG=/tmp/arcod-084.log
MOCKLOG=/tmp/arcod-084-mock.log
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
wait_status() {
  local id="$1" token="$2" want="$3" status=""
  for _ in $(seq 1 120); do
    get "/v1/applications/$id" "$token" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    sleep 1
  done
  fail "application $id stayed $status, wanted $want"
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
pkill -f 'mocks/citypay.mjs' >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
printf "%s\n" "$CHECK_OUT" | tail -1

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "citypay mock"
node mocks/citypay.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 30); do
  curl -fsS "http://127.0.0.1:$MOCK_PORT/health" >/dev/null 2>&1 && break
  sleep 1
done

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "http://localhost:$FEEDESK_PORT/v1/ping" "python fee desk"
wait_health "http://localhost:$INSPECTOR_PORT/v1/ping" "go inspector"
say "health: node + python + go + postgres + redis + s3 + keycloak + mailpit + citypay"

ANN="$(token ann)"
BEN="$(token ben)"
CLERK="$(token clerk)"
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$CLERK" ] || fail "no tokens"

say "an anonymous application is 401"
STATUS=$(post /v1/applications none '{"kind":"building","zone":"residential","areaSqm":220,"address":"12 Elm Street","description":"Rear extension"}')
[ "$STATUS" = "401" ] || fail "anonymous apply answered $STATUS"

say "ann files a building permit; the same address is 409 for ben"
STATUS=$(post /v1/applications "$ANN" '{"kind":"building","zone":"residential","areaSqm":220,"address":"12 Elm Street","description":"Two-storey rear extension with a garden room."}')
[ "$STATUS" = "201" ] || fail "apply answered $STATUS: $(cat "$BODY")"
ANN_APP="$(J .id)"
[ "$(J .status)" = "submitted" ] || fail "initial status $(J .status)"
STATUS=$(post /v1/applications "$BEN" '{"kind":"building","zone":"residential","areaSqm":220,"address":"12 Elm Street","description":"Same address again."}')
[ "$STATUS" = "409" ] || fail "duplicate address answered $STATUS, expected 409"
echo "ann application: $ANN_APP"

say "python prices it, the gateway is asked twice (503 then open)"
wait_status "$ANN_APP" "$ANN" awaiting_payment
get "/v1/applications/$ANN_APP" "$ANN" >/dev/null
[ "$(J .feeCents)" = "21900" ] || fail "fee $(J .feeCents), expected 21900"
[ "$(J .invoiceRef)" != "" ] || fail "empty invoice reference"
[ "$(curl -sS "http://127.0.0.1:$MOCK_PORT/stats" | jq -r .failedInvoices)" = "1" ] || fail "the gateway did not see the 503 retry"
[ "$(curl -sS "http://127.0.0.1:$MOCK_PORT/stats" | jq -r .invoices)" = "2" ] || fail "invoice calls are not 2"
echo "fee: 21900 cents, invoice $(J .invoiceRef), one retry"

say "the delayed reminder mails once"
for _ in $(seq 1 30); do
  get "/v1/applications/$ANN_APP" "$ANN" >/dev/null
  [ "$(J .reminderSent)" = "1" ] && break
  sleep 1
done
[ "$(J .reminderSent)" = "1" ] || fail "reminderSent stayed $(J .reminderSent)"
[ "$(mail_count 'Payment reminder')" = "1" ] || fail "reminder mail count is $(mail_count 'Payment reminder')"

say "evidence is stored byte-for-byte: a 1x1 PNG"
PNG=iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==
STATUS=$(post "/v1/applications/$ANN_APP/evidence" "$ANN" "{\"filename\":\"site.png\",\"contentType\":\"image/png\",\"content\":\"$PNG\"}")
[ "$STATUS" = "201" ] || fail "evidence upload answered $STATUS: $(cat "$BODY")"
[ "$(J .bytes)" = "70" ] || fail "stored bytes $(J .bytes), expected 70"
[ "$(J .evidenceCount)" = "1" ] || fail "evidence count $(J .evidenceCount)"

say "paying captures at the gateway; a second payment is 409"
STATUS=$(post "/v1/applications/$ANN_APP/pay" "$ANN" '{}')
[ "$STATUS" = "200" ] || fail "pay answered $STATUS: $(cat "$BODY")"
[ "$(J .status)" = "paid" ] || fail "pay status $(J .status)"
[ "$(J .receipt)" != "" ] || fail "empty receipt"
STATUS=$(post "/v1/applications/$ANN_APP/pay" "$ANN" '{}')
[ "$STATUS" = "409" ] || fail "second pay answered $STATUS, expected 409"

say "go inspects the object and node issues the permit"
wait_status "$ANN_APP" "$ANN" approved
get "/v1/applications/$ANN_APP" "$ANN" >/dev/null
PERMIT="$(J .permitNumber)"
[ "$(J .verdict)" = "pass" ] || fail "verdict $(J .verdict)"
[ "$(J .reportKey)" = "reports/$ANN_APP.json" ] || fail "report key $(J .reportKey)"
[ -n "$PERMIT" ] && [ "$PERMIT" != "null" ] || fail "no permit number"
[ "$(mail_count 'Permit approved')" = "1" ] || fail "approval mail count is $(mail_count 'Permit approved')"
echo "permit: $PERMIT"

say "the registry is public and filterable"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$BASE/v1/registry?zone=residential")
[ "$STATUS" = "200" ] || fail "registry answered $STATUS"
[ "$(J .total)" = "1" ] || fail "registry total $(J .total)"
[ "$(J '.items[0].permitNumber')" = "$PERMIT" ] || fail "registry item $(J '.items[0].permitNumber')"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$BASE/v1/registry?zone=industrial")
[ "$(J .total)" = "0" ] || fail "industrial registry total $(J .total)"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$BASE/v1/registry/$PERMIT")
[ "$STATUS" = "200" ] || fail "registry entry answered $STATUS"
[ "$(J .address)" = "12 Elm Street" ] || fail "registry address $(J .address)"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$BASE/v1/registry/PM-NOPE")
[ "$STATUS" = "404" ] || fail "unknown permit answered $STATUS"

say "ben files an event permit; a bad object and a crowd rule reject it"
STATUS=$(post /v1/applications "$BEN" '{"kind":"event","zone":"commercial","areaSqm":600,"address":"40 Market Square","description":"Weekend food market with a stage."}')
[ "$STATUS" = "201" ] || fail "ben apply answered $STATUS: $(cat "$BODY")"
BEN_APP="$(J .id)"
wait_status "$BEN_APP" "$BEN" awaiting_payment
get "/v1/applications/$BEN_APP" "$BEN" >/dev/null
[ "$(J .feeCents)" = "24000" ] || fail "event fee $(J .feeCents), expected 24000"
NOTIMAGE=bm90LWFuLWltYWdl
STATUS=$(post "/v1/applications/$BEN_APP/evidence" "$BEN" "{\"filename\":\"photo.bin\",\"contentType\":\"image/png\",\"content\":\"$NOTIMAGE\"}")
[ "$STATUS" = "201" ] || fail "bad evidence upload answered $STATUS: $(cat "$BODY")"
STATUS=$(post "/v1/applications/$BEN_APP/pay" "$BEN" '{}')
[ "$STATUS" = "200" ] || fail "ben pay answered $STATUS: $(cat "$BODY")"
wait_status "$BEN_APP" "$BEN" rejected
get "/v1/applications/$BEN_APP" "$BEN" >/dev/null
FINDINGS="$(J .findings)"
case "$FINDINGS" in
  *"not an image"*) ;;
  *) fail "findings do not name the bad object: $FINDINGS" ;;
esac
case "$FINDINGS" in
  *"crowd management"*) ;;
  *) fail "findings do not name the crowd rule: $FINDINGS" ;;
esac
[ "$(mail_count 'Permit rejected')" = "1" ] || fail "rejection mail count is $(mail_count 'Permit rejected')"
echo "rejected: $(J .verdict), findings: $(J .findings)"

say "staff stats are a token fact"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "403" ] || fail "applicant stats answered $STATUS, expected 403"
STATUS=$(get /v1/stats "$CLERK")
[ "$STATUS" = "200" ] || fail "clerk stats answered $STATUS"
[ "$(J .applications)" = "2" ] || fail "applications $(J .applications)"
[ "$(J .approved)" = "1" ] || fail "approved $(J .approved)"
[ "$(J .rejected)" = "1" ] || fail "rejected $(J .rejected)"
[ "$(J .awaitingPayment)" = "0" ] || fail "awaiting $(J .awaitingPayment)"
[ "$(J .collectedCents)" = "45900" ] || fail "collected $(J .collectedCents)"
[ "$(curl -sS "http://127.0.0.1:$MOCK_PORT/stats" | jq -r .charges)" = "2" ] || fail "charges are not 2"
echo "2 applications, 1 approved, 1 rejected, 45900 cents collected"

say "PASS: 3 runtimes, 6 systems, 5 jobs, Python prices and calls the gateway, Go checks the bytes, the registry is public"
