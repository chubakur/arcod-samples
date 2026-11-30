#!/usr/bin/env bash
# 060-trip-orchestrator: Keycloak customers, Postgres offers/trips, a Redis
# queue with a Node saga (hold flight -> hold hotel -> charge -> confirm), S3
# vouchers, Mailpit letters, a Go settlement ledger and a Python pricer.
# The airline, hotel and card processor are one host mock with three routes.
# Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
LEDGER_PORT="$((PORT + 1))"
PRICE_PORT="$((PORT + 2))"
MOCK_PORT="$((PORT + 3))"
BASE="http://localhost:$PORT"
LEDGER="http://localhost:$LEDGER_PORT"
PRICE="http://localhost:$PRICE_PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-060-body.json
MOCK_JS="/tmp/arcod-060-mock-$$.cjs"
MOCK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK_JS"
}
trap cleanup EXIT

# Keycloak publishes no port: tokens are minted inside the compose network.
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
filec() { curl -sS -o "$BODY" -w "%{http_code} %{content_type}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
statusof() { getc "$1" "${2:-}" >/dev/null; J .status; }

docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W012 for absent examples, W050 on Go bodies are known)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d >/dev/null

# The three suppliers are one host process, like a vendor sandbox.
cat > "$MOCK_JS" <<'MOCK_JS'
const http = require('http');
let charges = 0;
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    const send = (code, value) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(value));
    };
    let payload = {};
    try { payload = JSON.parse(body || '{}'); } catch (error) {}
    if (req.url === '/healthz') return send(200, { ok: true, charges });
    if (req.url === '/flight/hold' && req.method === 'POST') {
      if (payload.offerId === 'offer-nowings') return send(503, { error: 'no seats on this route' });
      return send(200, { ref: 'FL-' + payload.reference, expiresAt: new Date(Date.now() + 1800000).toISOString() });
    }
    if (req.url === '/flight/release' && req.method === 'POST') return send(200, { ok: true });
    if (req.url === '/hotel/hold' && req.method === 'POST') {
      if (payload.offerId === 'offer-soldout') return send(503, { error: 'no rooms' });
      return send(200, { ref: 'HT-' + payload.reference, expiresAt: new Date(Date.now() + 1800000).toISOString() });
    }
    if (req.url === '/hotel/release' && req.method === 'POST') return send(200, { ok: true });
    if (req.url === '/pay/charge' && req.method === 'POST') {
      const amount = Number(payload.amountCents || 0);
      if (amount > 500000) return send(200, { ref: 'PM-declined-' + payload.reference, status: 'declined', amountCents: amount });
      charges += 1;
      return send(200, { ref: 'PM-' + payload.reference, status: 'captured', amountCents: amount });
    }
    if (req.url === '/pay/refund' && req.method === 'POST') return send(200, { ok: true });
    send(404, { error: 'NotFound' });
  });
});
server.listen(Number(process.env.MOCK_PORT || 8099), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-060-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "$MOCK/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "$MOCK/healthz" >/dev/null || fail "supplier mock did not start"

for _ in $(seq 1 180); do curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BASE/healthz" >/dev/null || fail "node service did not become healthy"
for _ in $(seq 1 90); do curl -fsS "$LEDGER/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$LEDGER/healthz" >/dev/null || fail "go ledger is not healthy"
for _ in $(seq 1 90); do curl -fsS "$PRICE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$PRICE/healthz" >/dev/null || fail "python pricing is not healthy"
say "health: node + go + python + keycloak + postgres + redis + s3 + mailpit + supplier mock"

say "python pricing: fee and group discount, not in the edge"
[ "$(curl -sS -o "$BODY" -w "%{http_code}" -X POST "$PRICE/v1/quote" -H "content-type: application/json" -d '{"flightCents":42000,"hotelCents":56000,"guests":2}')" = "200" ] || fail "direct pricing call failed"
[ "$(J .amountCents)" = "209720" ] || fail "two guests price is $(J .amountCents)"
[ "$(J .feeCents)" = "13720" ] || fail "two guest fee is $(J .feeCents)"
[ "$(J .discountCents)" = "0" ] || fail "two guests must have no discount"
curl -sS -o "$BODY" -X POST "$PRICE/v1/quote" -H "content-type: application/json" -d '{"flightCents":42000,"hotelCents":56000,"guests":3}' >/dev/null
[ "$(J .amountCents)" = "299880" ] || fail "three guests price is $(J .amountCents)"
[ "$(J .discountCents)" = "14700" ] || fail "three guest discount is $(J .discountCents)"

say "identity: anonymous 401, tokens for ann, ben and ops"
[ "$(postc /v1/trips "" '{"offerId":"x","customerEmail":"ann@example.com","guests":1}')" = "401" ] || fail "anonymous createTrip must be 401"
ANN=$(token ann); BEN=$(token ben); OPS=$(token ops)
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$OPS" ] || fail "token minting failed"

say "catalogue: admin opens three offers, a customer cannot"
LISBON=$(jq -n '{destination:"Lisbon",hotelName:"Alfama Suites",nights:3,flightPriceCents:42000,hotelPriceCents:56000,seats:6}')
[ "$(postc /v1/offers "$ANN" "$LISBON")" = "403" ] || fail "customer createOffer must be 403"
[ "$(postc /v1/offers "$OPS" "$LISBON")" = "201" ] || fail "admin createOffer must be 201: $(cat "$BODY")"
OFFER_LISBON=$(J .id)
[ "$(J .seatsLeft)" = "6" ] || fail "fresh offer seats is $(J .seatsLeft)"
[ "$(postc /v1/offers "$OPS" "$LISBON")" = "409" ] || fail "duplicate offer must be 409"
[ "$(postc /v1/offers "$OPS" '{"destination":"Porto","hotelName":"Ribeira Rooms","nights":2,"flightPriceCents":31000,"hotelPriceCents":39000,"seats":4}')" = "201" ] || fail "porto offer must be 201"
OFFER_PORTO=$(J .id)
[ "$(postc /v1/offers "$OPS" '{"destination":"Maldives","hotelName":"Atoll Villas","nights":7,"flightPriceCents":380000,"hotelPriceCents":320000,"seats":2}')" = "201" ] || fail "maldives offer must be 201"
OFFER_MALDIVES=$(J .id)
[ "$(getj /v1/offers | jq length)" = "3" ] || fail "catalogue must hold three offers"

# The suppliers key their mocks by offer id, so the Porto copy is renamed to
# the sold-out route without a second catalogue entry.
docker compose -f "$COMPOSE" exec -T db psql -U arcod -d arcod -c "UPDATE offer SET id='offer-soldout' WHERE id='$OFFER_PORTO'" >/dev/null 2>&1 || true
[ "$(getj /v1/offers | jq -r '.[] | select(.id=="offer-soldout") | .destination')" = "Porto" ] || fail "porto offer was not renamed for the mock"
OFFER_PORTO="offer-soldout"

say "quote: the edge asks Python and stores nothing"
QUOTE2=$(jq -n --arg offer "$OFFER_LISBON" '{offerId:$offer,guests:2}')
QUOTE9=$(jq -n --arg offer "$OFFER_LISBON" '{offerId:$offer,guests:9}')
[ "$(postc /v1/quote "$ANN" "$QUOTE2")" = "201" ] || fail "quote must answer 201: $(cat "$BODY")"
[ "$(J .amountCents)" = "209720" ] || fail "quote amount is $(J .amountCents)"
[ "$(postc /v1/quote "$ANN" '{"offerId":"missing","guests":2}')" = "404" ] || fail "quote on a missing offer must be 404"
[ "$(postc /v1/quote "$ANN" "$QUOTE9")" = "400" ] || fail "nine guests must be 400"
say "happy path: saga holds flight and room, charges, writes the voucher"
TRIP_BODY=$(jq -n --arg offer "$OFFER_LISBON" '{offerId:$offer,customerEmail:"ann@example.com",guests:2}')
[ "$(postc /v1/trips "$ANN" "$TRIP_BODY")" = "201" ] || fail "createTrip must be 201: $(cat "$BODY")"
TRIP=$(J .id)
[ "$(J .status)" = "pending" ] || fail "fresh trip must be pending: $(J .status)"
[ "$(getc /v1/trips/$TRIP "$BEN")" = "403" ] || fail "a stranger must not read ann's trip"
[ "$(postc /v1/internal/trips/$TRIP/hold-flight "$ANN" '{}')" = "403" ] || fail "a customer must not drive a saga step"
for _ in $(seq 1 120); do
  STATUS=$(statusof "/v1/trips/$TRIP" "$ANN")
  if [ "$STATUS" = "confirmed" ] || [ "$STATUS" = "failed" ]; then break; fi
  sleep 0.25
done
[ "$STATUS" = "confirmed" ] || fail "trip is $STATUS: $(cat "$BODY")"
[ "$(J .flightRef)" = "FL-$TRIP" ] || fail "flight ref is $(J .flightRef)"
[ "$(J .hotelRef)" = "HT-$TRIP" ] || fail "hotel ref is $(J .hotelRef)"
[ "$(J .paymentRef)" = "PM-$TRIP" ] || fail "payment ref is $(J .paymentRef)"
[ "$(J .voucherKey)" = "vouchers/$TRIP.txt" ] || fail "voucher key is $(J .voucherKey)"

say "voucher: exact text bytes from S3, owner only"
HEAD=$(filec "/v1/trips/$TRIP/voucher" "$ANN")
[ "$HEAD" = "200 text/plain" ] || fail "voucher download is $HEAD"
grep -q "Lisbon" "$BODY" || fail "voucher does not name the destination"
grep -q "$TRIP" "$BODY" || fail "voucher does not name the trip"
[ "$(filec "/v1/trips/$TRIP/voucher" "$BEN" | cut -d' ' -f1)" = "403" ] || fail "a stranger must not read the voucher"

say "seats: the guarded decrement took exactly two"
[ "$(getj /v1/offers | jq -r --arg id "$OFFER_LISBON" '.[] | select(.id==$id) | .seatsLeft')" = "4" ] || fail "lisbon seats are not 4"

say "letter: a separate consumer mails the customer once"
MESSAGES=""
for _ in $(seq 1 80); do
  MESSAGES=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=50" 2>/dev/null || true)
  printf "%s" "$MESSAGES" | grep -q "ann@example.com" && break
  sleep 0.25
done
printf "%s" "$MESSAGES" | grep -q "ann@example.com" || fail "no letter to ann"
printf "%s" "$MESSAGES" | grep -q "Lisbon" || fail "the letter does not name the destination"

say "ledger: the Go consumer counted the payment for today"
DAY=$(date -u +%F)
for _ in $(seq 1 60); do
  curl -sS -o "$BODY" "$LEDGER/v1/ledger/$DAY" || true
  [ "$(J .payments)" = "1" ] && break
  sleep 0.25
done
[ "$(J .payments)" = "1" ] || fail "ledger payments is $(J .payments)"
[ "$(J .amountCents)" = "209720" ] || fail "ledger amount is $(J .amountCents)"

say "sold out at the hotel: the flight hold and the seats are released"
SOLD_BODY=$(jq -n --arg offer "$OFFER_PORTO" '{offerId:$offer,customerEmail:"ben@example.com",guests:1}')
[ "$(postc /v1/trips "$BEN" "$SOLD_BODY")" = "201" ] || fail "soldout trip must be 201: $(cat "$BODY")"
TRIP_SOLD=$(J .id)
for _ in $(seq 1 160); do
  STATUS=$(statusof "/v1/trips/$TRIP_SOLD" "$BEN")
  [ "$STATUS" = "failed" ] && break
  sleep 0.25
done
[ "$STATUS" = "failed" ] || fail "soldout trip is $STATUS"
[ "$(J .flightRef)" = "null" ] || fail "a failed trip still holds a flight: $(J .flightRef)"
case "$(J .failReason)" in *"hotel unavailable"*) ;; *) fail "failReason is $(J .failReason)";; esac
[ "$(filec "/v1/trips/$TRIP_SOLD/voucher" "$BEN" | cut -d' ' -f1)" = "409" ] || fail "a failed trip must not answer a voucher"
[ "$(getj /v1/offers | jq -r '.[] | select(.id=="offer-soldout") | .seatsLeft')" = "4" ] || fail "seats were not returned after the hotel failure"

say "declined card: both holds are compensated, no payment, seats back"
DECLINE_BODY=$(jq -n --arg offer "$OFFER_MALDIVES" '{offerId:$offer,customerEmail:"ben@example.com",guests:2}')
[ "$(postc /v1/trips "$BEN" "$DECLINE_BODY")" = "201" ] || fail "declined trip must be 201: $(cat "$BODY")"
TRIP_DECLINE=$(J .id)
for _ in $(seq 1 160); do
  STATUS=$(statusof "/v1/trips/$TRIP_DECLINE" "$BEN")
  [ "$STATUS" = "failed" ] && break
  sleep 0.25
done
[ "$STATUS" = "failed" ] || fail "declined trip is $STATUS"
[ "$(J .failReason)" = "card declined" ] || fail "failReason is $(J .failReason)"
[ "$(J .paymentRef)" = "null" ] || fail "a declined trip stored a payment ref"
[ "$(J .flightRef)" = "null" ] || fail "a declined trip still holds a flight"
[ "$(J .hotelRef)" = "null" ] || fail "a declined trip still holds a room"
[ "$(getj /v1/offers | jq -r --arg id "$OFFER_MALDIVES" '.[] | select(.id==$id) | .seatsLeft')" = "2" ] || fail "maldives seats were not returned"

say "stats: SQL counts, a sum, and the Go ledger tile"
[ "$(getc /v1/stats "$ANN")" = "403" ] || fail "customer stats must be 403"
[ "$(getc /v1/stats "$OPS")" = "200" ] || fail "admin stats must be 200"
[ "$(J .trips)" = "3" ] || fail "stats trips is $(J .trips)"
[ "$(J .confirmed)" = "1" ] || fail "stats confirmed is $(J .confirmed)"
[ "$(J .failed)" = "2" ] || fail "stats failed is $(J .failed)"
[ "$(J .revenueCents)" = "209720" ] || fail "stats revenue is $(J .revenueCents)"
[ "$(J .settledPayments)" = "1" ] || fail "stats settled payments is $(J .settledPayments)"
[ "$(J .settledCents)" = "209720" ] || fail "stats settled cents is $(J .settledCents)"

say "my trips and dead letters"
[ "$(getj /v1/trips "$ANN" | jq length)" = "1" ] || fail "ann must see one trip"
[ "$(getj /v1/trips "$BEN" | jq length)" = "2" ] || fail "ben must see two trips"
[ "$(getj /v1/dead | jq length)" = "0" ] || fail "dead letters: $(cat "$BODY")"

say "PASS"
