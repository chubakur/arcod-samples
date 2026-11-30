#!/usr/bin/env bash
# 057-marketplace-escrow: Keycloak sign-in, Postgres sellers/offers/orders,
# Redis queue + kv, MinIO statements, Mailpit letters and a host payment mock.
# A buyer pays, a Node consumer charges, a Go consumer splits the money, a
# Node consumer records the ledger, a Python service lays out the statement,
# and arbitration can refund the payout. Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8090}"
SETTLE_PORT="$((PORT + 1))"
STATEMENTS_PORT="$((PORT + 2))"
PAY_PORT="$((PORT + 3))"
BASE="http://localhost:$PORT"
SETTLE="http://localhost:$SETTLE_PORT"
STATEMENTS="http://localhost:$STATEMENTS_PORT"
PAY="http://localhost:$PAY_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"
MOCK="/tmp/arcod-escrow-mock-$$.mjs"
MOCK_PID=""
BODY=/tmp/arcod-057-body.json

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else "$ARCOD" "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 120 >&2 || true; fi
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK"
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

cat > "$MOCK" <<'MOCK_JS'
import http from 'node:http';
const charges = new Map();
const payouts = new Map();
const refunds = new Map();
const server = http.createServer((req, res) => {
  const send = (code, body) => { res.writeHead(code, { 'content-type': 'application/json' }); res.end(JSON.stringify(body)); };
  let raw = '';
  req.on('data', (chunk) => { raw += chunk; });
  req.on('end', () => {
    let body = {};
    try { body = JSON.parse(raw); } catch {}
    const id = String(body.orderId || '');
    if (req.method === 'GET' && req.url === '/stats') {
      return send(200, {
        charges: Object.fromEntries(charges),
        payouts: Object.fromEntries(payouts),
        refunds: Object.fromEntries(refunds),
      });
    }
    if (req.method !== 'POST') return send(404, { error: 'not found' });
    if (!id) return send(400, { error: 'orderId' });
    if (req.url === '/v1/charge') {
      const n = (charges.get(id) || 0) + 1;
      charges.set(id, n);
      if (n === 1) return send(503, { error: 'processor warming up' });
      return send(200, { ref: 'pay-' + id + '-' + n });
    }
    if (req.url === '/v1/payout') {
      if (!payouts.has(id)) payouts.set(id, 'po-' + id);
      return send(200, { ref: payouts.get(id) });
    }
    if (req.url === '/v1/refund') {
      if (!refunds.has(id)) refunds.set(id, 'rf-' + id);
      return send(200, { ref: refunds.get(id) });
    }
    send(404, { error: 'not found' });
  });
});
server.listen(Number(process.env.PAY_PORT || 8093), '0.0.0.0');
MOCK_JS
PAY_PORT="$PAY_PORT" node "$MOCK" >/tmp/arcod-057-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "$PAY/stats" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "$PAY/stats" >/dev/null || fail "payment mock did not start"

# Keycloak publishes no port: tokens are minted inside the compose network, by
# the service container, the way a real client would.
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

postc() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer ${2:-none}" -d "$3"; }
getc() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
getj() { getc "$1" "${2:-}" >/dev/null; cat "$BODY"; }

docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W050 on Go bodies is the known mixed-language warning)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d >/dev/null

for _ in $(seq 1 150); do curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BASE/healthz" >/dev/null || fail "node service did not become healthy"
for _ in $(seq 1 90); do curl -fsS "$SETTLE/v1/settlement/ping" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$SETTLE/v1/settlement/ping" | jq -e ".ok == true" >/dev/null || fail "go settlement ping failed"
for _ in $(seq 1 60); do curl -fsS "$STATEMENTS/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$STATEMENTS/healthz" >/dev/null || fail "python statement service is not healthy"
say "health: node + go + python + keycloak + postgres + redis + s3 + mailpit + payment mock"

say "go quote: the same integer split the consumer uses"
Q=$(curl -fsS -X POST "$SETTLE/v1/settlement/quote" -H "content-type: application/json" -d '{"amountCents":12500,"feeBps":1000}')
[ "$(printf "%s" "$Q" | jq -r .feeCents)" = "1250" ] || fail "go fee is wrong: $Q"
[ "$(printf "%s" "$Q" | jq -r .payoutCents)" = "11250" ] || fail "go payout is wrong: $Q"

say "identity: anonymous 401, tokens for two sellers, two buyers and ops"
[ "$(getc /v1/offers)" = "200" ] || fail "offers must be public"
[ "$(postc /v1/offers "" '{"title":"x","priceCents":1000,"stock":1}')" = "401" ] || fail "anonymous listing must be 401"
ANN=$(token ann); BEN=$(token ben); CAT=$(token cat); DAN=$(token dan); OPS=$(token ops)
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$CAT" ] && [ -n "$DAN" ] && [ -n "$OPS" ] || fail "token minting failed"

say "seller: profile once, duplicate 409, plan decides the frozen commission"
[ "$(postc /v1/sellers "$ANN" '{"displayName":"Ann Shop","email":"ann@shop.test","country":"DE","plan":"standard","payoutAccount":"DE00"}')" = "201" ] || fail "ann seller must be 201"
ANN_SID=$(J .id)
[ "$(postc /v1/sellers "$ANN" '{"displayName":"Ann Shop","email":"ann@shop.test","country":"DE","plan":"standard","payoutAccount":"DE00"}')" = "409" ] || fail "second profile must be 409"
[ "$(postc /v1/sellers "$CAT" '{"displayName":"Bad","email":"nope","country":"DE","plan":"standard","payoutAccount":"X"}')" = "400" ] || fail "bad email must be 400"
[ "$(postc /v1/sellers "$BEN" '{"displayName":"Ben Pro","email":"ben@shop.test","country":"FR","plan":"pro","payoutAccount":"FR00"}')" = "201" ] || fail "ben seller must be 201"
BEN_SID=$(J .id)
[ "$(getc /v1/sellers/me "$CAT")" = "404" ] || fail "buyer without profile must be 404"

say "offers: seller only, public shelf, two listings"
[ "$(postc /v1/offers "$CAT" '{"title":"Nope","priceCents":1000,"stock":1}')" = "403" ] || fail "buyer listing must be 403"
[ "$(postc /v1/offers "$ANN" '{"title":"Vintage lamp","priceCents":12500,"stock":2,"currency":"EUR"}')" = "201" ] || fail "ann offer must be 201"
LAMP=$(J .id)
[ "$(J .status)" = "active" ] || fail "new offer must be active"
[ "$(postc /v1/offers "$BEN" '{"title":"Pro camera","priceCents":10000,"stock":1,"currency":"EUR"}')" = "201" ] || fail "ben offer must be 201"
CAMERA=$(J .id)
[ "$(getj /v1/offers | jq length)" = "2" ] || fail "public shelf must list two offers"

say "order: 201, replay 200, own offer 403"
ORDER1="{\"offerId\":\"$LAMP\",\"clientOrderId\":\"c-1\",\"buyerEmail\":\"cat@buyer.test\"}"
[ "$(postc /v1/orders "$CAT" "$ORDER1")" = "201" ] || fail "first order must be 201"
ORD1=$(J .id)
[ "$(J .amountCents)" = "12500" ] || fail "order amount must be 12500"
[ "$(J .status)" = "pending_payment" ] || fail "fresh order must be pending_payment"
[ "$(postc /v1/orders "$CAT" "$ORDER1")" = "200" ] || fail "replayed order must be 200"
[ "$(J .id)" = "$ORD1" ] || fail "replay must return the same order"
OWN_CODE=$(postc /v1/orders "$ANN" "{\"offerId\":\"$LAMP\",\"clientOrderId\":\"own-1\",\"buyerEmail\":\"ann@shop.test\"}")
[ "$OWN_CODE" = "403" ] || fail "seller buying own offer must be 403, got $OWN_CODE $(cat "$BODY") token ${#ANN}"

say "charge: the mock 503 is retried, order paid, buyer letter sent"
for _ in $(seq 1 120); do getc "/v1/orders/$ORD1" "$CAT" >/dev/null; [ "$(J .status)" = "paid" ] || [ "$(J .status)" = "settled" ] && break; sleep 0.25; done
CALLS=$(curl -fsS "$PAY/stats" | jq -r --arg id "$ORD1" '.charges[$id] // 0')
[ "$CALLS" = "2" ] || fail "payment mock saw $CALLS charges, want 2"

say "settle: Go consumer splits 12500 into 1250 + 11250"
for _ in $(seq 1 180); do getc "/v1/orders/$ORD1" "$CAT" >/dev/null; [ "$(J .status)" = "settled" ] && break; sleep 0.25; done
[ "$(J .status)" = "settled" ] || fail "order stuck in $(J .status)"
[ "$(J .feeCents)" = "1250" ] || fail "feeCents is $(J .feeCents)"
[ "$(J .payoutCents)" = "11250" ] || fail "payoutCents is $(J .payoutCents)"
[ "$(J .paymentRef)" = "pay-$ORD1-2" ] || fail "payment ref is $(J .paymentRef)"

say "ledger and statement: two entries, Python layout in S3"
[ "$(getj "/v1/orders/$ORD1/ledger" "$CAT" | jq length)" = "2" ] || fail "ledger must hold fee and payout"
[ "$(getj "/v1/orders/$ORD1/ledger" "$CAT" | jq -r '.[] | select(.kind == "fee") | .amountCents')" = "1250" ] || fail "fee ledger entry is wrong"
[ "$(getj "/v1/orders/$ORD1/ledger" "$CAT" | jq -r '.[] | select(.kind == "payout") | .amountCents')" = "11250" ] || fail "payout ledger entry is wrong"
curl -fsS -D /tmp/arcod-057-head -o /tmp/arcod-057-st.txt "$BASE/v1/orders/$ORD1/statement" -H "authorization: Bearer $CAT"
grep -qi "^content-type: text/plain" /tmp/arcod-057-head || fail "statement is not text/plain"
grep -q "commission:   1250 cents" /tmp/arcod-057-st.txt || fail "statement has no commission"
grep -q "payout:       11250 cents" /tmp/arcod-057-st.txt || fail "statement has no payout"

say "resettle: the Go kv marker makes a replay a no-op"
[ "$(postc "/v1/orders/$ORD1/resettle" "$OPS" '{}')" = "200" ] || fail "admin resettle must be 200"
sleep 2
[ "$(getj "/v1/orders/$ORD1/ledger" "$CAT" | jq length)" = "2" ] || fail "resettle duplicated the ledger"
[ "$(curl -fsS "$PAY/stats" | jq -r --arg id "$ORD1" '.payouts[$id] // ""')" = "po-$ORD1" ] || fail "payout ref changed"

say "stock: the second unit sells, the third call is 409, shelf hides the sold-out offer"
ORDER2="{\"offerId\":\"$LAMP\",\"clientOrderId\":\"c-2\",\"buyerEmail\":\"cat@buyer.test\"}"
[ "$(postc /v1/orders "$CAT" "$ORDER2")" = "201" ] || fail "second order must be 201"
ORD2=$(J .id)
SOLD_CODE=$(postc /v1/orders "$DAN" "{\"offerId\":\"$LAMP\",\"clientOrderId\":\"d-1\",\"buyerEmail\":\"dan@buyer.test\"}")
[ "$SOLD_CODE" = "409" ] || fail "sold-out offer must be 409, got $SOLD_CODE $(cat "$BODY")"
[ "$(getj "/v1/offers?sellerId=$ANN_SID" | jq length)" = "0" ] || fail "sold-out offer must leave the shelf"

say "pro plan: 10000 split 500 + 9500 by the Go consumer"
ORDER3="{\"offerId\":\"$CAMERA\",\"clientOrderId\":\"d-2\",\"buyerEmail\":\"dan@buyer.test\"}"
PRO_CODE=$(postc /v1/orders "$DAN" "$ORDER3")
[ "$PRO_CODE" = "201" ] || fail "pro order must be 201, got $PRO_CODE $(cat "$BODY")"
ORD3=$(J .id)
for _ in $(seq 1 180); do getc "/v1/orders/$ORD3" "$DAN" >/dev/null; [ "$(J .status)" = "settled" ] && break; sleep 0.25; done
[ "$(J .feeCents)" = "500" ] || fail "pro feeCents is $(J .feeCents)"
[ "$(J .payoutCents)" = "9500" ] || fail "pro payoutCents is $(J .payoutCents)"

say "dispute: buyer only, once, on a settled order"
[ "$(postc "/v1/orders/$ORD1/dispute" "$DAN" '{"reason":"not mine"}')" = "403" ] || fail "foreign dispute must be 403"
[ "$(postc "/v1/orders/$ORD1/dispute" "$CAT" '{"reason":"lamp is broken"}')" = "201" ] || fail "buyer dispute must be 201"
DIS=$(J .id)
[ "$(postc "/v1/orders/$ORD1/dispute" "$CAT" '{"reason":"again"}')" = "409" ] || fail "second dispute must be 409"
[ "$(getj "/v1/orders/$ORD1" "$CAT" | jq -r .status)" = "disputed" ] || fail "order must be disputed"

say "arbitration: only admin, refund reverses the payout, mail to the buyer"
[ "$(postc "/v1/disputes/$DIS/resolve" "$ANN" '{"refund":true}')" = "403" ] || fail "non-admin resolve must be 403"
[ "$(postc "/v1/disputes/$DIS/resolve" "$OPS" '{"refund":true}')" = "201" ] || fail "admin resolve must be 201"
[ "$(J .resolution)" = "refunded" ] || fail "dispute resolution is $(J .resolution)"
[ "$(getj "/v1/orders/$ORD1" "$CAT" | jq -r .status)" = "refunded" ] || fail "order must be refunded"
[ "$(getj "/v1/orders/$ORD1" "$CAT" | jq -r .refundRef)" = "rf-$ORD1" ] || fail "refund ref is missing"
[ "$(getj "/v1/orders/$ORD1/ledger" "$CAT" | jq length)" = "3" ] || fail "ledger must hold the refund"
[ "$(getj "/v1/orders/$ORD1/ledger" "$CAT" | jq -r '.[] | select(.kind == "refund") | .amountCents')" = "-11250" ] || fail "refund entry is wrong"
[ "$(postc "/v1/disputes/$DIS/resolve" "$OPS" '{"refund":true}')" = "409" ] || fail "second resolve must be 409"

say "isolation: a foreign buyer sees 403, the seller sees her own order"
[ "$(getc "/v1/orders/$ORD1" "$DAN")" = "403" ] || fail "foreign order read must be 403"
[ "$(getc "/v1/orders/$ORD1" "$ANN")" = "200" ] || fail "seller must read her own order"
[ "$(getj "/v1/orders/$ORD1" "$ANN" | jq -r .status)" = "refunded" ] || fail "seller sees the refunded order"
[ "$(getc "/v1/orders/$ORD2" "$ANN")" = "200" ] || fail "seller must read the second order"
for _ in $(seq 1 180); do getc "/v1/orders/$ORD2" "$ANN" >/dev/null; [ "$(J .status)" = "settled" ] && break; sleep 0.25; done
[ "$(J .status)" = "settled" ] || fail "second order must settle"

say "mail: receipt, payout and arbitration letters in Mailpit"
for _ in $(seq 1 60); do
  MESSAGES=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=50" 2>/dev/null || true)
  printf "%s" "$MESSAGES" | grep -q "Dispute refunded for order $ORD1" && break
  sleep 0.25
done
printf "%s" "$MESSAGES" | grep -q "Payment received for order $ORD1" || fail "buyer receipt is missing"
printf "%s" "$MESSAGES" | grep -q "Payout for order $ORD1" || fail "payout letter is missing"
printf "%s" "$MESSAGES" | grep -q "Dispute refunded for order $ORD1" || fail "arbitration letter is missing"

say "dead letters"
[ "$(getj /v1/dead | jq length)" = "0" ] || fail "dead letters must be empty"

printf "\nPASS 057-marketplace-escrow: 6 external systems (keycloak, postgres, redis, s3, mailpit, payment mock), 3 runtimes (node, go, python), 3 consumers (%s)\n" "$BASE"