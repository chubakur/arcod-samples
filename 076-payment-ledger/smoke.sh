#!/usr/bin/env bash
# 076-payment-ledger: Postgres ledger, Redis (kv + queue + stream), S3 receipts
# and statements, ClickHouse analytics, Keycloak, Mailpit and an FX mock.
# Node door + Go guard + Python books.
#
# The smoke also re-checks the closed arcod issues this example exercises:
# #76/#93 blob parity, #92 Python sql+kv, #94 actor email, #99 request(),
# #105 websocket auth, #106 auth before validation, #107 A126 service effects,
# #108 io.claim, #109 olapAppendMany, #110 two SQL services, #111 W048 catch,
# #112 Go regexp. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8097
GUARD_PORT=8098
BOOKS_PORT=8099
BASE="http://localhost:$PORT"
GUARD_BASE="http://localhost:$GUARD_PORT"
BOOKS_BASE="http://localhost:$BOOKS_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-076-body.json
BODY2=/tmp/arcod-076-body2.json
MAIL=/tmp/arcod-076-mail.json
MOCKLOG=/tmp/arcod-076-mock.log
LOG=/tmp/arcod-076.log
WS_LOG=/tmp/arcod-076-ws.txt
MOCK_PID=""
RUN_PID=""
PERIOD="$(date +%Y-%m)"

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() {
  local file="$BODY"
  if [ "$#" -ge 2 ]; then file="$2"; fi
  jq -r "$1" "$file"
}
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
ws_status() {
  curl -s -o /dev/null -w "%{http_code}" --max-time 2 \
    -H "Connection: Upgrade" -H "Upgrade: websocket" \
    -H "Sec-WebSocket-Version: 13" -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
    -H "authorization: Bearer $2" \
    "$BASE/ws?topic=account:$1" || true
}

cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 200 >&2 || true
  fi
  [ -n "$RUN_PID" ] && kill "$RUN_PID" >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod
pkill -f '076-payment-ledger/mocks/fx.mjs' >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
if printf "%s\n" "$CHECK_OUT" | grep -q "W048"; then printf "%s\n" "$CHECK_OUT" >&2; fail "W048 still fires on the caught remote call"; fi
say "check: 0 errors, no W048 (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
# The image tag does not change with the migration plan, so compose must
# rebuild explicitly; otherwise a previous body/migration is reused (#25).
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "fx mock on :9097"
node mocks/fx.mjs >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:9097/healthz 2>/dev/null || true)" = "200" ] && break
  sleep 0.25
done
[ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:9097/healthz 2>/dev/null || true)" = "200" ] || { cat "$MOCKLOG"; fail "fx mock did not start"; }

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
for _ in $(seq 1 240); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" 2>/dev/null || true)" = "200" ] && break
  sleep 1
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" 2>/dev/null || true)" = "200" ] || { tail -160 "$LOG"; fail "api did not start"; }
for url in "$GUARD_BASE/v1/ping" "$BOOKS_BASE/v1/ping"; do
  OK=""
  for _ in $(seq 1 180); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true)" = "200" ] && { OK=1; break; }
    sleep 1
  done
  [ -n "$OK" ] || { tail -160 "$LOG"; fail "worker did not start: $url"; }
done
say "health: node + go + python + postgres + redis + s3 + clickhouse + keycloak + mailpit"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "#106 anonymous create with an empty body is 401, not 400"
STATUS=$(post /v1/accounts none '{}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS (schema leaked?)"
echo "401 Unauthorized"

say "#99 request(): method, path, suffix, query and a header"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" -H "x-api-key: key-1" -H "authorization: Bearer probe" "$BASE/v1/echo/check?x=1")
[ "$STATUS" = "200" ] || fail "echo answered $STATUS"
[ "$(J .method)" = "GET" ] || fail "echo method: $(J .method)"
[ "$(J .suffix)" = "/check" ] || fail "echo suffix: $(J .suffix)"
[ "$(J .apiKey)" = "key-1" ] || fail "echo x-api-key: $(J .apiKey)"
case "$(J .query)" in *'"x":"1"'*) ;; *) fail "echo query: $(J .query)" ;; esac

say "open accounts for ann and ben"
STATUS=$(post /v1/accounts "$ANN" '{"currency":"EUR","label":"Ann wallet"}')
[ "$STATUS" = "201" ] || fail "open ann answered $STATUS"
ANN_ACC=$(J .id)
[ "$(J .ownerEmail)" = "ann@example.com" ] || fail "#94 actor email missing: $(J .ownerEmail)"
STATUS=$(post /v1/accounts "$BEN" '{"currency":"EUR","label":"Ben wallet"}')
[ "$STATUS" = "201" ] || fail "open ben answered $STATUS"
BEN_ACC=$(J .id)
[ -n "$ANN_ACC" ] && [ -n "$BEN_ACC" ] || fail "account ids missing"

say "#105 websocket: anonymous 401, non-owner 403, owner 101"
STATUS=$(ws_status "$ANN_ACC" "")
[ "$STATUS" = "401" ] || fail "anonymous ws answered $STATUS"
STATUS=$(ws_status "$ANN_ACC" "$BEN")
[ "$STATUS" = "403" ] || fail "non-owner ws answered $STATUS"
STATUS=$(ws_status "$ANN_ACC" "$ANN")
[ "$STATUS" = "101" ] || fail "owner ws answered $STATUS"
echo "401 / 403 / 101"

say "live feed: owner receives the cleared transfer"
rm -f "$WS_LOG"
node mocks/ws-client.mjs "$PORT" "$WS_LOG" "$ANN_ACC" "$ANN" &
WS_PID=$!
for _ in $(seq 1 80); do [ -s "$WS_LOG" ] && break; sleep 0.25; done
grep -q ready "$WS_LOG" 2>/dev/null || fail "websocket did not subscribe ($(cat "$WS_LOG" 2>/dev/null))"

say "#108 concurrent top-ups with one idempotency key credit once"
curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE/v1/accounts/$ANN_ACC/topups" -H "content-type: application/json" -H "authorization: Bearer $ANN" -d '{"amountMinor":10000,"idempotencyKey":"top-1"}' >/tmp/arcod-076-top1.status &
P1=$!
curl -sS -o "$BODY2" -w "%{http_code}" -X POST "$BASE/v1/accounts/$ANN_ACC/topups" -H "content-type: application/json" -H "authorization: Bearer $ANN" -d '{"amountMinor":10000,"idempotencyKey":"top-1"}' >/tmp/arcod-076-top2.status &
P2=$!
wait "$P1" "$P2"
S1=$(cat /tmp/arcod-076-top1.status)
S2=$(cat /tmp/arcod-076-top2.status)
[ "$S1" = "201" ] && [ "$S2" = "201" ] || fail "concurrent top-ups answered $S1/$S2"
get "/v1/accounts/$ANN_ACC" "$ANN" >/dev/null
[ "$(J .balanceMinor)" = "10000" ] || fail "claim let two top-ups through: balance $(J .balanceMinor)"
echo "balance 10000 after two racing requests"

say "#107 transactional transfer: debit, credit, two entries and the outbox"
STATUS=$(post /v1/transfers "$ANN" "{\"fromAccountId\":\"$ANN_ACC\",\"toAccountId\":\"$BEN_ACC\",\"amountMinor\":5000,\"memo\":\"invoice 42\",\"idempotencyKey\":\"tr-1\"}")
[ "$STATUS" = "201" ] || { cat "$BODY"; fail "clean transfer answered $STATUS"; }
TR1=$(J .id)
get "/v1/accounts/$ANN_ACC" "$ANN" >/dev/null
[ "$(J .balanceMinor)" = "5000" ] || fail "debit did not move: $(J .balanceMinor)"
get "/v1/accounts/$BEN_ACC" "$BEN" >/dev/null
[ "$(J .balanceMinor)" = "5000" ] || fail "credit did not move: $(J .balanceMinor)"

say "overdraft is a 409 and leaves both balances alone"
BEFORE=$(J .balanceMinor)
STATUS=$(post /v1/transfers "$ANN" "{\"fromAccountId\":\"$ANN_ACC\",\"toAccountId\":\"$BEN_ACC\",\"amountMinor\":999999,\"memo\":\"too much\",\"idempotencyKey\":\"tr-over\"}")
[ "$STATUS" = "409" ] || fail "overdraft answered $STATUS"
get "/v1/accounts/$ANN_ACC" "$ANN" >/dev/null
[ "$(J .balanceMinor)" = "$BEFORE" ] || fail "overdraft moved the balance"

say "#111 caught FX failure answers the fallback"
STATUS=$(post /v1/quote "$ANN" '{"base":"EUR","quote":"USD"}')
[ "$STATUS" = "200" ] || fail "quote answered $STATUS"
[ "$(J .source)" = "fx" ] || fail "quote source: $(J .source)"
[ "$(J .rateBps)" = "10850" ] || fail "quote rate: $(J .rateBps)"
STATUS=$(post /v1/quote "$ANN" '{"base":"GBP","quote":"USD"}')
[ "$STATUS" = "200" ] || fail "dead FX desk answered $STATUS"
[ "$(J .source)" = "fallback" ] || fail "fallback source: $(J .source)"
[ "$(J .rateBps)" = "10000" ] || fail "fallback rate: $(J .rateBps)"

say "#76/#112 Go guard reads the S3 receipt and regexp-flags a card number"
STATUS=$(post /v1/transfers "$ANN" "{\"fromAccountId\":\"$ANN_ACC\",\"toAccountId\":\"$BEN_ACC\",\"amountMinor\":2500,\"memo\":\"card 4111 1111 1111 1111\",\"idempotencyKey\":\"tr-flag\"}")
[ "$STATUS" = "201" ] || fail "flagged transfer answered $STATUS"
TR2=$(J .id)
wait_transfer() {
  local id="$1" phase="$2"
  for _ in $(seq 1 120); do
    get "/v1/transfers/$id" "$ANN" >/dev/null || true
    [ "$(J .phase 2>/dev/null || true)" = "$phase" ] && return 0
    sleep 0.5
  done
  cat "$BODY"; return 1
}
wait_transfer "$TR1" cleared || fail "clean transfer was not cleared"
wait_transfer "$TR2" flagged || fail "card transfer was not flagged"
get "/v1/transfers/$TR2" "$ANN" >/dev/null
[ "$(J .risk)" -ge 60 ] || fail "flagged risk: $(J .risk)"
case "$(J .findings)" in *card_number*) ;; *) fail "findings: $(J .findings)" ;; esac
echo "clean cleared, card flagged"

for _ in $(seq 1 60); do [ -s "$WS_LOG" ] && break; sleep 0.25; done
case "$(cat "$WS_LOG" 2>/dev/null)" in cleared:*) ;; *) fail "live feed did not deliver: $(cat "$WS_LOG" 2>/dev/null)" ;; esac
wait "$WS_PID" || true

say "#109 analytics batch: one appendMany insert, distinct count"
STATUS=$(post /v1/analytics/rebuild "$ANN" "{\"period\":\"$PERIOD\"}")
[ "$STATUS" = "202" ] || fail "rebuild answered $STATUS"
for _ in $(seq 1 120); do
  get "/v1/analytics?period=$PERIOD" "$ANN" >/dev/null || true
  [ "$(J .count 2>/dev/null || echo 0)" -ge 2 ] && break
  sleep 0.5
done
[ "$(J .count)" = "2" ] || { cat "$BODY"; fail "analytics count is $(J .count)"; }
[ "$(J .volumeMinor)" = "7500" ] || fail "analytics volume is $(J .volumeMinor)"
echo "count 2, volume 7500"

say "#110/#92 two SQL runtimes and Python sql+kv: statement job"
STATUS=$(post /v1/statements "$ANN" "{\"accountId\":\"$ANN_ACC\",\"period\":\"$PERIOD\"}")
[ "$STATUS" = "202" ] || fail "requestStatement answered $STATUS"
STMT=$(J .id)
for _ in $(seq 1 120); do
  get "/v1/statements/$STMT" "$ANN" >/dev/null || true
  [ "$(J .phase 2>/dev/null || true)" = "ready" ] && break
  sleep 0.5
done
[ "$(J .phase)" = "ready" ] || { cat "$BODY"; fail "statement is $(J .phase)"; }
[ "$(J .rows)" = "3" ] || fail "statement rows: $(J .rows)"
[ "$(J .totalMinor)" = "2500" ] || fail "statement total: $(J .totalMinor)"
case "$(J .blobKey)" in statements/*.csv) ;; *) fail "statement blob: $(J .blobKey)" ;; esac
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" "$BOOKS_BASE/v1/stats")
[ "$STATUS" = "200" ] || fail "python stats answered $STATUS"
[ "$(J .built)" = "1" ] || fail "python kv counter: $(J .built)"
echo "statement ready, python kv counter 1"

say "letters: welcome, flagged and statement"
FOUND_WELCOME=0
FOUND_FLAG=0
FOUND_STMT=0
for _ in $(seq 1 60); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  FOUND_WELCOME=$(jq -r '[.messages[] | select(.Subject | startswith("Payment account opened"))] | length' "$MAIL")
  FOUND_FLAG=$(jq -r '[.messages[] | select(.Subject | startswith("Transfer flagged"))] | length' "$MAIL")
  FOUND_STMT=$(jq -r '[.messages[] | select(.Subject | startswith("Statement ready"))] | length' "$MAIL")
  [ "$FOUND_WELCOME" -ge 1 ] && [ "$FOUND_FLAG" -ge 1 ] && [ "$FOUND_STMT" -ge 1 ] && break
  sleep 0.5
done
[ "$FOUND_WELCOME" -ge 1 ] || fail "welcome letter missing (#94)"
[ "$FOUND_FLAG" -ge 1 ] || fail "flagged letter missing"
[ "$FOUND_STMT" -ge 1 ] || fail "statement letter missing"

say "edges: 404 and 403"
STATUS=$(get "/v1/transfers/00000000-0000-0000-0000-000000000000" "$ANN")
[ "$STATUS" = "404" ] || fail "unknown transfer answered $STATUS"
STATUS=$(get "/v1/accounts/$ANN_ACC" "$BEN")
[ "$STATUS" = "403" ] || fail "foreign account answered $STATUS"

say "PASS: ledger, claims, transactions, Go guard, batch analytics, Python statement, live feed"
