#!/usr/bin/env bash
# 067-bid-exchange: Postgres campaigns and auctions, Redis pacing/queue,
# ClickHouse deliveries, S3 creatives and invoice CSVs, Keycloak advertisers,
# Mailpit letters, three DSP endpoints behind one host mock.
# Node exchange + Go pacer + Python billing.
#
# The smoke runs five auctions: the exchange wins the first one at the second
# price, the frequency cap sends the second to a DSP, the third exhausts the
# daily budget (Go counter -> budget_exhausted -> Node pauses the campaign) and
# the fourth falls through to a DSP because the campaign is paused. Then a US
# auction, two click beacons (one duplicated), stats from ClickHouse, the daily
# close, the Python invoice with its CSV, and both letters. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
PACER_PORT="$((PORT + 1))"
BILLING_PORT="$((PORT + 2))"
MOCK_PORT="${MOCK_PORT:-8095}"
BASE="http://localhost:$PORT"
PACER_BASE="http://localhost:$PACER_PORT"
BILLING_BASE="http://localhost:$BILLING_PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-067-body.json
MAIL=/tmp/arcod-067-mail.json
MOCK_JS=/tmp/arcod-067-mock-$$.cjs
MOCK_PID=""
TODAY="$(date -u +%Y-%m-%d)"

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }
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
post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer ${2:-none}" -d "$3"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }
redis_get() { docker compose -f "$COMPOSE" exec -T queue redis-cli GET "$1" | tr -d "\r\n"; }

cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
  if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK_JS"
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E "^[^ ]+:[0-9]+:[0-9]+  error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo built

# Three DSPs on one mock host. North bids only in DE, south only in US, house
# bids the floor everywhere. The exchange's own campaign must outbid them.
cat > "$MOCK_JS" <<'MOCK_JS'
const http = require('http');
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    const send = (code, value) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(value));
    };
    if (req.url === '/healthz') return send(200, { ok: true });
    let payload = {};
    try { payload = JSON.parse(body || '{}'); } catch (error) {}
    const floor = Math.max(0, Number(payload.floorCents || 0));
    const country = String(payload.country || '').toUpperCase();
    if (req.url === '/north/v1/bid' && req.method === 'POST') {
      if (country !== 'DE') return send(204, {});
      return send(200, { bidder: 'north', bidCents: floor + 60, markup: '<div id="dsp-north">north</div>' });
    }
    if (req.url === '/south/v1/bid' && req.method === 'POST') {
      if (country !== 'US') return send(204, {});
      return send(200, { bidder: 'south', bidCents: floor + 30, markup: '<div id="dsp-south">south</div>' });
    }
    if (req.url === '/house/v1/bid' && req.method === 'POST') {
      return send(200, { bidder: 'house', bidCents: Math.max(floor, 1), markup: '<div id="dsp-house">house</div>' });
    }
    send(404, { error: 'NotFound' });
  });
});
server.listen(Number(process.env.MOCK_PORT || 8095), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-067-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "$MOCK/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "$MOCK/healthz" >/dev/null || fail "DSP mock did not start"

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
for url in "$BASE/healthz" "$PACER_BASE/healthz" "$BILLING_BASE/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url is not healthy"
done
echo "health: node + go + python + postgres + redis + clickhouse + s3 + keycloak + mailpit + DSP mock"

ANN=$(token ann)
BEN=$(token ben)
OPS=$(token ops)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"
[ -n "$OPS" ] || fail "no token for ops"

say "anonymous campaign creation is 401"
STATUS=$(post /v1/campaigns none '{"name":"Nope","country":"DE","category":"fashion","bidCents":10,"dailyBudgetCents":100,"creativeHtml":"<div>nope</div>"}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS: $(cat "$BODY")"
echo "401 Unauthorized"

say "advertiser creates two campaigns"
STATUS=$(post /v1/campaigns "$ANN" '{"name":"Nordic Shoes","country":"DE","category":"fashion","bidCents":200,"dailyBudgetCents":300,"creativeHtml":"<div id=\"shoes\">Nordic Shoes</div>"}')
[ "$STATUS" = "201" ] || fail "create shoes answered $STATUS: $(cat "$BODY")"
SHOES=$(J .id)
[ "$(J .advertiserEmail)" = "ann@example.com" ] || fail "campaign owner is not the token email"
[ "$(J .state)" = "active" ] || fail "new campaign is not active"
[ "$(J .creativeKey)" = "creatives/$SHOES.html" ] || fail "creative key is wrong"
STATUS=$(post /v1/campaigns "$ANN" '{"name":"House Brand","country":"US","category":"general","bidCents":140,"dailyBudgetCents":1000,"creativeHtml":"<div id=\"house\">House Brand</div>"}')
[ "$STATUS" = "201" ] || fail "create house answered $STATUS: $(cat "$BODY")"
HOUSE=$(J .id)
[ "$SHOES" != "$HOUSE" ] || fail "two campaigns share one id"
echo "campaigns $SHOES (DE, bid 200, budget 300) and $HOUSE (US, bid 140)"

say "auction 1: the exchange wins at the second price"
STATUS=$(post /v1/auctions none '{"placement":"home-top","country":"DE","userId":"u1","floorCents":100,"category":"fashion"}')
[ "$STATUS" = "200" ] || fail "auction 1 answered $STATUS: $(cat "$BODY")"
[ "$(J .bidder)" = "exchange" ] || fail "auction 1 winner is $(J .bidder)"
[ "$(J .campaignId)" = "$SHOES" ] || fail "auction 1 served $(J .campaignId)"
[ "$(J .priceCents)" = "160" ] || fail "auction 1 price is $(J .priceCents), expected the 160 second price"
case "$(J .creative)" in *"Nordic Shoes"*) ;; *) fail "creative was not read from S3: $(J .creative)";; esac
A1=$(J .auctionId)
echo "won by exchange at 160 (north bid 160, house 100)"

say "auction 2: the frequency cap sends the same user to the DSP"
STATUS=$(post /v1/auctions none '{"placement":"home-top","country":"DE","userId":"u1","floorCents":100,"category":"fashion"}')
[ "$STATUS" = "200" ] || fail "auction 2 answered $STATUS: $(cat "$BODY")"
[ "$(J .bidder)" = "north" ] || fail "auction 2 winner is $(J .bidder)"
[ "$(J .priceCents)" = "100" ] || fail "auction 2 price is $(J .priceCents), expected 100"
[ "$(J .campaignId)" = "" ] || fail "auction 2 served campaign $(J .campaignId)"
echo "capped, north won at 100"

say "auction 3: the budget is spent, Go pauses the campaign"
STATUS=$(post /v1/auctions none '{"placement":"home-top","country":"DE","userId":"u2","floorCents":100,"category":"fashion"}')
[ "$STATUS" = "200" ] || fail "auction 3 answered $STATUS: $(cat "$BODY")"
[ "$(J .campaignId)" = "$SHOES" ] || fail "auction 3 did not serve the shoes campaign"
[ "$(J .priceCents)" = "160" ] || fail "auction 3 price is $(J .priceCents)"
STATE=""
for _ in $(seq 1 60); do
  get /v1/campaigns "$ANN" >/dev/null
  STATE=$(J ".[] | select(.id == \"$SHOES\") | .state")
  [ "$STATE" = "paused" ] && break
  sleep 0.5
done
[ "$STATE" = "paused" ] || fail "campaign state is '$STATE', expected paused"
SPENT=$(J ".[] | select(.id == \"$SHOES\") | .spentCents")
[ "$SPENT" = "320" ] || fail "SQL spent is $SPENT, expected 320"
RSPENT=$(redis_get "pace:spend:$SHOES")
[ "$RSPENT" = "320" ] || fail "Redis pacing counter is '$RSPENT', expected 320"
RWINS=$(redis_get "pace:wins:$SHOES")
[ "$RWINS" = "2" ] || fail "Redis wins counter is '$RWINS', expected 2"
echo "paused: SQL spent 320, Redis pace:spend 320, wins 2"

say "auction 4: a paused campaign is skipped"
STATUS=$(post /v1/auctions none '{"placement":"home-top","country":"DE","userId":"u3","floorCents":100,"category":"fashion"}')
[ "$STATUS" = "200" ] || fail "auction 4 answered $STATUS: $(cat "$BODY")"
[ "$(J .bidder)" = "north" ] || fail "auction 4 winner is $(J .bidder)"
echo "paused campaign absent, north won"

say "auction 5: the US campaign wins its own auction"
STATUS=$(post /v1/auctions none '{"placement":"home-top","country":"US","userId":"u1","floorCents":100,"category":"general"}')
[ "$STATUS" = "200" ] || fail "auction 5 answered $STATUS: $(cat "$BODY")"
[ "$(J .campaignId)" = "$HOUSE" ] || fail "auction 5 served $(J .campaignId)"
[ "$(J .priceCents)" = "130" ] || fail "auction 5 price is $(J .priceCents), expected 130"
A5=$(J .auctionId)
case "$(J .creative)" in *"House Brand"*) ;; *) fail "house creative was not read from S3";; esac
echo "house campaign won at 130"

say "clicks: one billable click per auction"
STATUS=$(post "/v1/clicks/$A1" none '{}')
[ "$STATUS" = "200" ] || fail "click 1 answered $STATUS: $(cat "$BODY")"
STATUS=$(post "/v1/clicks/$A1" none '{}')
[ "$STATUS" = "200" ] || fail "duplicate click answered $STATUS: $(cat "$BODY")"
[ "$(J .clicked)" = "true" ] || fail "duplicate click lost the flag"
STATUS=$(post "/v1/clicks/$A5" none '{}')
[ "$STATUS" = "200" ] || fail "click on auction 5 answered $STATUS"
STATUS=$(post "/v1/clicks/00000000-0000-0000-0000-000000000000" none '{}')
[ "$STATUS" = "404" ] || fail "unknown click answered $STATUS"
echo "duplicate beacon is one click, 404 for an unknown auction"

say "stats: SQL budget plus ClickHouse deliveries"
STATUS=$(get "/v1/campaigns/$SHOES/stats" "$ANN")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS: $(cat "$BODY")"
[ "$(J .impressions)" = "2" ] || fail "shoes impressions are $(J .impressions), expected 2"
[ "$(J .clicks)" = "1" ] || fail "shoes clicks are $(J .clicks), expected 1"
[ "$(J .spendCents)" = "320" ] || fail "shoes spend is $(J .spendCents), expected 320"
[ "$(J .users)" = "2" ] || fail "shoes users are $(J .users), expected 2"
[ "$(J .ctr)" = "0.5" ] || fail "shoes CTR is $(J .ctr), expected 0.5"
STATUS=$(get "/v1/campaigns/$HOUSE/stats" "$ANN")
[ "$(J .impressions)" = "1" ] || fail "house impressions are $(J .impressions)"
[ "$(J .clicks)" = "1" ] || fail "house clicks are $(J .clicks)"
[ "$(J .spendCents)" = "130" ] || fail "house spend is $(J .spendCents)"
STATUS=$(get "/v1/campaigns/$SHOES/stats" "$BEN")
[ "$STATUS" = "403" ] || fail "a stranger read the stats ($STATUS)"
echo "shoes 2/1/320/2 CTR 0.5; house 1/1/130; stranger 403"

say "closeDay is admin only and queues the Python job"
STATUS=$(post /v1/billing/days "$ANN" "{\"day\":\"$TODAY\"}")
[ "$STATUS" = "403" ] || fail "a non-admin closed the day ($STATUS)"
STATUS=$(post /v1/billing/days "$OPS" "{\"day\":\"$TODAY\"}")
[ "$STATUS" = "202" ] || fail "closeDay answered $STATUS: $(cat "$BODY")"
[ "$(J .queued)" = "true" ] || fail "closeDay did not queue"
echo "202 queued for $TODAY"

say "Python writes the invoice, Node delivers the letter"
INVOICE=""
for _ in $(seq 1 90); do
  get /v1/invoices "$ANN" >/dev/null
  INVOICE=$(J ".[] | select(.day == \"$TODAY\" and .state == \"delivered\") | .id" || true)
  [ -n "$INVOICE" ] && break
  sleep 1
done
[ -n "$INVOICE" ] || fail "no delivered invoice for $TODAY"
get "/v1/invoices/$INVOICE" "$ANN" >/dev/null
[ "$(J '.invoice.totalCents')" = "450" ] || fail "invoice total is $(J '.invoice.totalCents'), expected 450"
[ "$(J '.invoice.impressions')" = "3" ] || fail "invoice impressions are $(J '.invoice.impressions')"
[ "$(J '.invoice.clicks')" = "2" ] || fail "invoice clicks are $(J '.invoice.clicks')"
[ "$(J '.invoice.csvKey')" = "invoices/$TODAY/$(J '.invoice.advertiserId').csv" ] || fail "CSV key is $(J '.invoice.csvKey')"
[ "$(J '.lines | length')" = "2" ] || fail "invoice has $(J '.lines | length') lines"
[ "$(J '[.lines[].totalCents] | add')" = "450" ] || fail "invoice lines do not sum to the total"
echo "invoice $INVOICE: 450 cents, 3 impressions, 2 clicks, 2 lines, CSV in S3"

say "a second close is 409"
STATUS=$(post /v1/billing/days "$OPS" "{\"day\":\"$TODAY\"}")
[ "$STATUS" = "409" ] || fail "duplicate close answered $STATUS"
echo "409 Conflict"

say "Mailpit has the budget alert and the invoice"
FOUND_BUDGET=""
FOUND_INVOICE=""
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  FOUND_BUDGET=$(jq -r '[.messages[] | select(.Subject | startswith("Budget exhausted"))] | length' "$MAIL")
  FOUND_INVOICE=$(jq -r '[.messages[] | select(.Subject | startswith("Invoice"))] | length' "$MAIL")
  [ "$FOUND_BUDGET" -ge 1 ] && [ "$FOUND_INVOICE" -ge 1 ] && break
  sleep 0.5
done
[ "$FOUND_BUDGET" -ge 1 ] || fail "budget alert letter is missing"
[ "$FOUND_INVOICE" -ge 1 ] || fail "invoice letter is missing"
echo "letters: budget alert + invoice"

say "bad input and 404s"
STATUS=$(post /v1/auctions none '{"placement":"home-top","country":"DE","userId":"u9","floorCents":-5,"category":"fashion"}')
[ "$STATUS" = "400" ] || fail "negative floor answered $STATUS"
STATUS=$(get "/v1/invoices/00000000-0000-0000-0000-000000000000" "$ANN")
[ "$STATUS" = "404" ] || fail "missing invoice answered $STATUS"
STATUS=$(get /v1/campaigns none)
[ "$STATUS" = "401" ] || fail "anonymous campaign list answered $STATUS"
echo "400, 404, 401"

printf "\nPASS 067-bid-exchange\n"
