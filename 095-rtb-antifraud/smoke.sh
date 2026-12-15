#!/usr/bin/env bash
# 095-rtb-antifraud: RTB exchange with a Go Vickrey bidder on Redis, Python
# antifraud consumer and Node SQL/OLAP clearing. Six systems: PostgreSQL,
# Redis (kv + queue), ClickHouse, MinIO/S3, Keycloak, Mailpit.
#
# Scenario: two DE fashion campaigns and one US campaign; Vickrey second price
# 160 across three impressions (low budget alert, every third charge settled);
# budget-capped fourth auction at 20; C1 exhausted, C2 wins at the 100 floor;
# fast click, suspicious UA, third click (behavior anomaly) and IP farm are
# rejected and mailed; an overdrawn fourth impression is declined by the
# balance guard. ClickHouse stats, Redis pacing counters, day close with
# settled charges, signed act and CSV export, then PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT=8100
BIDDER_PORT=8101
ANTIFRAUD_PORT=8102
BASE="http://localhost:$PORT"
BIDDER="http://localhost:$BIDDER_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-095-body.json
MAIL=/tmp/arcod-095-mail.json
LOG=/tmp/arcod-095.log
T="$(date -u +%Y-%m-%d)"
UA_OK="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"
UA_CURL="curl/8.0"

say() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }
at() { printf '%sT%sZ' "$T" "$1"; }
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
" "$1" 2>/dev/null
}
post() { local data="$3"; [ -n "$data" ] || data='{}'; curl -sS -o "$BODY" -w '%{http_code}' -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" --data-binary "$data"; }
get() { curl -sS -o "$BODY" -w '%{http_code}' "$BASE$1" -H "authorization: Bearer $2"; }
bid() { curl -sS -o "$BODY" -w '%{http_code}' -X POST "$BIDDER/v1/bid" -H "content-type: application/json" --data-binary "$1"; }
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
wait_event() {
  local id="$1" wanted="$2" state=""
  for _ in $(seq 1 180); do
    get "/v1/events/$id" "$OPS" >/dev/null 2>&1 || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "$wanted" ] && return 0
    sleep 0.5
  done
  cat "$BODY" >&2 || true
  fail "event $id never became $wanted (got $state)"
}
auction() {
  local data code
  data="$(jq -nc --arg p "$1" --arg c "$2" --arg k "$3" --arg u "$4" --argjson f "$5" '{placement:$p,country:$c,category:$k,userId:$u,floorCents:$f}')"
  code="$(bid "$data")"
  [ "$code" = "200" ] || fail "bid answered $code: $(cat "$BODY")"
  AUCTION="$(J .auctionId)"
  WINNER="$(J .campaignId)"
  PRICE="$(J .priceCents)"
}
track_event() {
  local data code
  data="$(jq -nc --arg a "$1" --arg k "$2" --arg ip "$3" --arg ua "$4" --arg at "$5" '{auctionId:$a,kind:$k,ip:$ip,userAgent:$ua,occurredAt:$at}')"
  code="$(post /v1/track none "$data")"
  [ "$code" = "200" ] || fail "track $2 on $1 answered $code: $(cat "$BODY")"
  EV="$(J .eventId)"
}
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=100" |
    jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
}
redis_get() { docker compose -f "$COMPOSE" exec -T queue redis-cli GET "$1" | tr -d '\r\n'; }
cleanup() {
  if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
  arcod_run run --down --impl . >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2; exit 1' ERR

say "stop the previous stack"
cleanup

say "check and build"
arcod_run check . >/dev/null
arcod_run build --impl . >/dev/null

say "run (Api 8100, Bidder 8101, Antifraud 8102)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$BIDDER_PORT/v1/ping" "bidder (go)"
wait_health "http://localhost:$ANTIFRAUD_PORT/v1/ping" "antifraud (python)"

ANN="$(token ann)"
BEN="$(token ben)"
OPS="$(token ops)"
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$OPS" ] || fail "keycloak tokens"

say "auth, advertisers and funds"
[ "$(post /v1/campaigns none '{}')" = "401" ] || fail "anonymous createCampaign must be 401"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "advertiser must not read admin board"
code="$(post /v1/advertisers "$ANN" '{"name":"Ann Ads"}')"
[ "$code" = "201" ] || fail "register ann: $code $(cat "$BODY")"
ANN_ID="$(J .id)"
[ "$(J .email)" = "ann@example.com" ] || fail "ann email from token"
[ "$(J .balanceCents)" = "0" ] || fail "new advertiser balance 0"
[ "$(post /v1/advertisers "$ANN" '{"name":"Ann Ads"}')" = "409" ] || fail "duplicate register must be 409"
code="$(post /v1/advertisers "$BEN" '{"name":"Ben Ads"}')"
[ "$code" = "201" ] || fail "register ben: $code"
BEN_ID="$(J .id)"
[ "$(post "/v1/advertisers/$ANN_ID/funds" "$ANN" '{"amountCents":100}')" = "403" ] || fail "advertiser must not top up"
code="$(post "/v1/advertisers/$ANN_ID/funds" "$OPS" '{"amountCents":1000}')"
[ "$code" = "200" ] || fail "fund ann: $code $(cat "$BODY")"
[ "$(J .balanceCents)" = "1000" ] || fail "ann balance 1000"
code="$(post "/v1/advertisers/$BEN_ID/funds" "$OPS" '{"amountCents":350}')"
[ "$code" = "200" ] || fail "fund ben: $code"
[ "$(J .balanceCents)" = "350" ] || fail "ben balance 350"
[ "$(post "/v1/advertisers/$ANN_ID/funds" "$OPS" '{"amountCents":0}')" = "400" ] || fail "zero top up must be 400"

say "campaigns go to SQL, S3 and Redis"
data="$(jq -nc --arg name "Nordic Shoes" --arg placement "home-top" --arg country "de" --arg category "fashion" --argjson bid 200 --argjson budget 500 --arg html '<div id="shoes">Nordic Shoes</div>' '{name:$name,placement:$placement,country:$country,category:$category,bidCents:$bid,dailyBudgetCents:$budget,creativeHtml:$html}')"
code="$(post /v1/campaigns "$ANN" "$data")"
[ "$code" = "201" ] || fail "create C1: $code $(cat "$BODY")"
C1="$(J .id)"
[ "$(J .country)" = "DE" ] || fail "country normalized"
[ "$(J .state)" = "active" ] || fail "new campaign active"
[ "$(J .creativeKey)" = "creatives/$C1.html" ] || fail "creative key"
data="$(jq -nc --arg name "Winter Jackets" --arg placement "home-top" --arg country "DE" --arg category "fashion" --argjson bid 160 --argjson budget 400 --arg html '<div id="jackets">Winter Jackets</div>' '{name:$name,placement:$placement,country:$country,category:$category,bidCents:$bid,dailyBudgetCents:$budget,creativeHtml:$html}')"
code="$(post /v1/campaigns "$BEN" "$data")"
[ "$code" = "201" ] || fail "create C2: $code $(cat "$BODY")"
C2="$(J .id)"
data="$(jq -nc --arg name "House Brand" --arg placement "home-top" --arg country "US" --arg category "general" --argjson bid 90 --argjson budget 200 --arg html '<div id="house">House Brand</div>' '{name:$name,placement:$placement,country:$country,category:$category,bidCents:$bid,dailyBudgetCents:$budget,creativeHtml:$html}')"
code="$(post /v1/campaigns "$ANN" "$data")"
[ "$code" = "201" ] || fail "create C3: $code $(cat "$BODY")"
C3="$(J .id)"
[ "$(get "/v1/campaigns/$C1" "$BEN")" = "403" ] || fail "stranger must not read campaign"
[ "$(get "/v1/campaigns/$C1" "$OPS")" = "200" ] || fail "admin reads campaign"
data="$(jq -nc --arg name "Bad" --arg placement "home-top" --arg country "123" --arg category "fashion" --argjson bid 100 --argjson budget 500 --arg html '<div id="bad">badddddddd</div>' '{name:$name,placement:$placement,country:$country,category:$category,bidCents:$bid,dailyBudgetCents:$budget,creativeHtml:$html}')"
[ "$(post /v1/campaigns "$ANN" "$data")" = "400" ] || fail "bad country must be 400"

say "bidder: validation, targeting and the second-price auction"
[ "$(bid '{"placement":"home-top","country":"DE","category":"fashion","userId":"u0","floorCents":-5}')" = "400" ] || fail "negative floor must be 400"
auction "home-top" "FR" "fashion" "u0" 10
[ "$WINNER" = "" ] && [ "$PRICE" = "0" ] || fail "no FR campaign expected, got $WINNER at $PRICE"
auction "home-top" "DE" "fashion" "u1" 100
[ "$WINNER" = "$C1" ] || fail "auction 1 winner $WINNER, expected C1"
[ "$PRICE" = "160" ] || fail "auction 1 price $PRICE, expected second price 160"
A1="$AUCTION"
[ "$(J .creativeKey)" = "creatives/$C1.html" ] || fail "bid creative key"

say "impression 1 (u1) is valid, reserves 160; a fast click is fraud"
track_event "$A1" "impression" "10.0.0.1" "$UA_OK" "$(at 10:00:00)"
EV_A1="$EV"
wait_event "$EV_A1" "valid"
get "/v1/events/$EV_A1" "$OPS" >/dev/null
[ "$(J .valid)" = "true" ] || fail "A1 impression valid"
[ "$(J .chargeState)" = "reserved" ] || fail "A1 charge reserved: $(J .chargeState)"
[ "$(J .amountCents)" = "160" ] || fail "A1 amount 160"
[ "$(J .userId)" = "u1" ] || fail "A1 userId from bid record"
track_event "$A1" "click" "10.0.0.1" "$UA_OK" "$(at 10:00:00.100)"
EV_A1_CLICK="$EV"
wait_event "$EV_A1_CLICK" "fraud"
get "/v1/events/$EV_A1_CLICK" "$OPS" >/dev/null
[ "$(J .reasons)" = "fast_click" ] || fail "fast click reasons: $(J .reasons)"
[ "$(post /v1/track none '{"auctionId":"auc-missing","kind":"impression","ip":"10.0.0.1","userAgent":"Mozilla/5.0 test agent","occurredAt":"2026-12-15T10:00:00Z"}')" = "404" ] || fail "unknown auction track must be 404"
[ "$(post /v1/track none "$(jq -nc --arg a "$A1" '{auctionId:$a,kind:"view",ip:"10.0.0.1",userAgent:"Mozilla/5.0 test agent",occurredAt:"2026-12-15T10:00:00Z"}')")" = "400" ] || fail "bad kind must be 400"

say "impressions 2 and 3 settle the first three charges at 480; low budget alert"
auction "home-top" "DE" "fashion" "u2" 100
[ "$WINNER" = "$C1" ] && [ "$PRICE" = "160" ] || fail "auction 2 expected C1@160, got $WINNER@$PRICE"
A2="$AUCTION"
track_event "$A2" "impression" "10.0.0.2" "$UA_OK" "$(at 10:01:00)"
wait_event "$EV" "valid"
get "/v1/events/$EV" "$OPS" >/dev/null
[ "$(J .chargeState)" = "reserved" ] || fail "A2 charge reserved"
auction "home-top" "DE" "fashion" "u3" 100
[ "$WINNER" = "$C1" ] && [ "$PRICE" = "160" ] || fail "auction 3 expected C1@160, got $WINNER@$PRICE"
A3="$AUCTION"
track_event "$A3" "impression" "10.0.0.3" "$UA_OK" "$(at 10:02:00)"
wait_event "$EV" "valid"
get "/v1/events/$EV" "$OPS" >/dev/null
[ "$(J .chargeState)" = "reserved" ] || fail "A3 event chargeState at settle"
for _ in $(seq 1 40); do
  get /v1/advertiser "$ANN" >/dev/null
  [ "$(J .reservedCents)" = "0" ] && break
  sleep 0.25
done
get /v1/advertiser "$ANN" >/dev/null
[ "$(J .balanceCents)" = "520" ] || fail "ann balance after 3 charges: $(J .balanceCents)"
[ "$(J .reservedCents)" = "0" ] || fail "ann reserved after auto settle: $(J .reservedCents)"
get "/v1/events/$EV_A1" "$OPS" >/dev/null
[ "$(J .chargeState)" = "settled" ] || fail "A1 chargeState after auto settle: $(J .chargeState)"

say "auction 4 is budget-capped at 20 and its curl UA is fraud"
auction "home-top" "DE" "fashion" "u4" 100
[ "$WINNER" = "$C1" ] || fail "auction 4 winner $WINNER"
[ "$PRICE" = "20" ] || fail "auction 4 price capped at remaining 20, got $PRICE"
A4="$AUCTION"
track_event "$A4" "impression" "10.0.0.4" "$UA_CURL" "$(at 10:03:00)"
EV_A4="$EV"
wait_event "$EV_A4" "fraud"
get "/v1/events/$EV_A4" "$OPS" >/dev/null
[ "$(J .reasons)" = "suspicious_ua" ] || fail "curl UA reasons: $(J .reasons)"

say "auction 5 falls to C2 at the 100 floor"
auction "home-top" "DE" "fashion" "u5" 100
[ "$WINNER" = "$C2" ] || fail "auction 5 winner $WINNER, expected C2"
[ "$PRICE" = "100" ] || fail "auction 5 price $PRICE, expected floor 100"
A5="$AUCTION"
track_event "$A5" "impression" "10.0.0.5" "$UA_OK" "$(at 10:04:00)"
wait_event "$EV" "valid"
get "/v1/events/$EV" "$OPS" >/dev/null
[ "$(J .chargeState)" = "reserved" ] || fail "A5 charge reserved"

say "u-behave: three impressions and three clicks; the third click is a burst"
auction "home-top" "DE" "fashion" "u-behave" 100
[ "$WINNER" = "$C2" ] && [ "$PRICE" = "100" ] || fail "auction 6 expected C2@100"
A6="$AUCTION"
track_event "$A6" "impression" "10.0.1.1" "$UA_OK" "$(at 11:00:00)"
wait_event "$EV" "valid"
track_event "$A6" "click" "10.0.2.1" "$UA_OK" "$(at 11:00:10)"
wait_event "$EV" "valid"
get "/v1/events/$EV" "$OPS" >/dev/null
[ "$(J .chargeState)" = "none" ] || fail "valid click chargeState none: $(J .chargeState)"
auction "home-top" "DE" "fashion" "u-behave" 100
[ "$WINNER" = "$C2" ] && [ "$PRICE" = "100" ] || fail "auction 7 expected C2@100"
A7="$AUCTION"
track_event "$A7" "impression" "10.0.1.2" "$UA_OK" "$(at 11:01:00)"
wait_event "$EV" "valid"
for _ in $(seq 1 40); do
  get /v1/advertiser "$BEN" >/dev/null
  [ "$(J .reservedCents)" = "0" ] && break
  sleep 0.25
done
get /v1/advertiser "$BEN" >/dev/null
[ "$(J .balanceCents)" = "50" ] || fail "ben balance after 3 charges: $(J .balanceCents)"
[ "$(J .reservedCents)" = "0" ] || fail "ben reserved after auto settle: $(J .reservedCents)"
track_event "$A7" "click" "10.0.2.2" "$UA_OK" "$(at 11:01:10)"
wait_event "$EV" "valid"

say "auction 8 is valid but overdrawn; its third click is behavior_anomaly"
auction "home-top" "DE" "fashion" "u-behave" 100
[ "$WINNER" = "$C2" ] && [ "$PRICE" = "100" ] || fail "auction 8 expected C2@100"
A8="$AUCTION"
track_event "$A8" "impression" "10.0.1.3" "$UA_OK" "$(at 11:02:00)"
wait_event "$EV" "valid"
get "/v1/events/$EV" "$OPS" >/dev/null
[ "$(J .chargeState)" = "declined" ] || fail "A8 charge must be declined: $(J .chargeState)"
[ "$(J .amountCents)" = "100" ] || fail "A8 amount 100"
get /v1/advertiser "$BEN" >/dev/null
[ "$(J .balanceCents)" = "50" ] || fail "ben balance protected at 50: $(J .balanceCents)"
[ "$(J .reservedCents)" = "0" ] || fail "ben reserved 0 after decline"
track_event "$A8" "click" "10.0.2.3" "$UA_OK" "$(at 11:02:10)"
EV_A8_CLICK="$EV"
wait_event "$EV_A8_CLICK" "fraud"
get "/v1/events/$EV_A8_CLICK" "$OPS" >/dev/null
[ "$(J .reasons)" = "behavior_anomaly" ] || fail "third click reasons: $(J .reasons)"

say "US campaign: two valid impressions at 20, the third event from one IP is ip_farm"
auction "home-top" "US" "general" "u9a" 20
[ "$WINNER" = "$C3" ] && [ "$PRICE" = "20" ] || fail "auction 9 expected C3@20, got $WINNER@$PRICE"
A9="$AUCTION"
track_event "$A9" "impression" "10.0.0.9" "$UA_OK" "$(at 12:00:00)"
wait_event "$EV" "valid"
get "/v1/events/$EV" "$OPS" >/dev/null
[ "$(J .chargeState)" = "reserved" ] || fail "A9 charge reserved"
auction "home-top" "US" "general" "u9b" 20
[ "$WINNER" = "$C3" ] && [ "$PRICE" = "20" ] || fail "auction 10 expected C3@20"
A10="$AUCTION"
track_event "$A10" "impression" "10.0.0.9" "$UA_OK" "$(at 12:01:00)"
wait_event "$EV" "valid"
auction "home-top" "US" "general" "u9c" 20
[ "$WINNER" = "$C3" ] && [ "$PRICE" = "20" ] || fail "auction 11 expected C3@20"
A11="$AUCTION"
track_event "$A11" "impression" "10.0.0.9" "$UA_OK" "$(at 12:02:00)"
EV_A11="$EV"
wait_event "$EV_A11" "fraud"
get "/v1/events/$EV_A11" "$OPS" >/dev/null
[ "$(J .reasons)" = "ip_farm" ] || fail "ip farm reasons: $(J .reasons)"

say "Redis pacing counters match auction wins"
[ "$(redis_get "rtb:spent:$C1:$T")" = "500" ] || fail "C1 pacing counter: $(redis_get "rtb:spent:$C1:$T")"
[ "$(redis_get "rtb:spent:$C2:$T")" = "400" ] || fail "C2 pacing counter: $(redis_get "rtb:spent:$C2:$T")"
[ "$(redis_get "rtb:spent:$C3:$T")" = "60" ] || fail "C3 pacing counter: $(redis_get "rtb:spent:$C3:$T")"

say "ClickHouse stats: CTR, eCPM and reach"
get "/v1/campaigns/$C1/stats" "$ANN" >/dev/null
[ "$(J .impressions)" = "3" ] || fail "C1 impressions: $(J .impressions)"
[ "$(J .clicks)" = "0" ] || fail "C1 clicks: $(J .clicks)"
[ "$(J .spendCents)" = "480" ] || fail "C1 spend: $(J .spendCents)"
[ "$(J .users)" = "3" ] || fail "C1 users: $(J .users)"
[ "$(J .ctr)" = "0" ] || fail "C1 ctr: $(J .ctr)"
[ "$(J .ecpm)" = "160000" ] || fail "C1 ecpm: $(J .ecpm)"
get "/v1/campaigns/$C2/stats" "$BEN" >/dev/null
[ "$(J .impressions)" = "4" ] || fail "C2 impressions: $(J .impressions)"
[ "$(J .clicks)" = "2" ] || fail "C2 clicks: $(J .clicks)"
[ "$(J .spendCents)" = "300" ] || fail "C2 spend: $(J .spendCents)"
[ "$(J .users)" = "2" ] || fail "C2 users: $(J .users)"
[ "$(J .ctr)" = "0.5" ] || fail "C2 ctr: $(J .ctr)"
[ "$(J .ecpm)" = "75000" ] || fail "C2 ecpm: $(J .ecpm)"
get "/v1/campaigns/$C3/stats" "$OPS" >/dev/null
[ "$(J .impressions)" = "2" ] || fail "C3 impressions: $(J .impressions)"
[ "$(J .spendCents)" = "40" ] || fail "C3 spend: $(J .spendCents)"
[ "$(J .ecpm)" = "20000" ] || fail "C3 ecpm: $(J .ecpm)"
[ "$(get "/v1/campaigns/$C1/stats" "$BEN")" = "403" ] || fail "stranger stats must be 403"

say "Mailpit: one low-budget letter and four fraud alerts"
FOUND_LOW=""
FOUND_FRAUD=""
for _ in $(seq 1 60); do
  mail_api_out="$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=100")"
  printf '%s' "$mail_api_out" > "$MAIL"
  FOUND_LOW="$(jq -r '[.messages[] | select(.Subject | startswith("Low budget"))] | length' "$MAIL")"
  FOUND_FRAUD="$(jq -r '[.messages[] | select(.Subject | startswith("Fraud alert"))] | length' "$MAIL")"
  [ "$FOUND_LOW" = "1" ] && [ "$FOUND_FRAUD" = "4" ] && break
  sleep 0.5
done
[ "$FOUND_LOW" = "1" ] || fail "low budget letters: $FOUND_LOW"
[ "$FOUND_FRAUD" = "4" ] || fail "fraud alerts: $FOUND_FRAUD"

say "board before close: 11 valid, 4 fraud, 780 settled, 40 reserved, 100 declined"
[ "$(get /v1/board "$OPS")" = "200" ] || fail "board"
[ "$(J .advertisers)" = "2" ] || fail "board advertisers: $(J .advertisers)"
[ "$(J .campaigns)" = "3" ] || fail "board campaigns: $(J .campaigns)"
[ "$(J .events)" = "15" ] || fail "board events: $(J .events)"
[ "$(J .validEvents)" = "11" ] || fail "board validEvents: $(J .validEvents)"
[ "$(J .fraudEvents)" = "4" ] || fail "board fraudEvents: $(J .fraudEvents)"
[ "$(J .settledCents)" = "780" ] || fail "board settledCents: $(J .settledCents)"
[ "$(J .reservedCents)" = "40" ] || fail "board reservedCents: $(J .reservedCents)"
[ "$(J .declinedCents)" = "100" ] || fail "board declinedCents: $(J .declinedCents)"
[ "$(J .metrics)" = "11" ] || fail "board metrics: $(J .metrics)"
[ "$(J .acts)" = "0" ] || fail "board acts before close: $(J .acts)"

say "closeDay: settles remaining charges, signs act, writes CSV"
[ "$(post /v1/billing/days "$ANN" "$(jq -nc --arg d "$T" '{day:$d}')")" = "403" ] || fail "advertiser must not close day"
[ "$(post /v1/billing/days "$OPS" '{"day":"not-a-day"}')" = "400" ] || fail "bad day must be 400"
data="$(jq -nc --arg d "$T" '{day:$d}')"
code="$(post /v1/billing/days "$OPS" "$data")"
[ "$code" = "200" ] || fail "closeDay: $code $(cat "$BODY")"
[ "$(J .actKey)" = "days/$T/act.json" ] || fail "actKey: $(J .actKey)"
[ "$(J .csvKey)" = "days/$T/export.csv" ] || fail "csvKey: $(J .csvKey)"
SIG="$(J .signature)"
[ "$SIG" != "null" ] && [ "$SIG" != "" ] || fail "act signature missing"
[ "$(post /v1/billing/days "$OPS" "$data")" = "409" ] || fail "second close must be 409"
[ "$(get "/v1/billing/days/$T/act" "$OPS")" = "200" ] || fail "act read"
[ "$(J .impressions)" = "9" ] || fail "act impressions: $(J .impressions)"
[ "$(J .clicks)" = "2" ] || fail "act clicks: $(J .clicks)"
[ "$(J .fraudEvents)" = "4" ] || fail "act fraudEvents: $(J .fraudEvents)"
[ "$(J .eventCount)" = "15" ] || fail "act eventCount: $(J .eventCount)"
[ "$(J .settledCents)" = "820" ] || fail "act settledCents: $(J .settledCents)"
[ "$(J .declinedCents)" = "100" ] || fail "act declinedCents: $(J .declinedCents)"
[ "$(J .signature)" = "$SIG" ] || fail "act signature mismatch"
DIGEST="$(J .digest)"
[ "$DIGEST" != "null" ] && [ "$DIGEST" != "" ] || fail "act digest missing"
[ "$(get "/v1/billing/days/$T/export.csv" "$OPS")" = "200" ] || fail "export csv"
grep -q 'eventId,auctionId,campaignId,advertiserId,kind,userId,priceCents,amountCents,state,chargeState,reasons,occurredAt' "$BODY" || fail "csv header"
grep -q "$EV_A1" "$BODY" || fail "csv has valid event"
grep -q "fast_click" "$BODY" || fail "csv has fast_click"
grep -q "suspicious_ua" "$BODY" || fail "csv has suspicious_ua"
grep -q "behavior_anomaly" "$BODY" || fail "csv has behavior_anomaly"
grep -q "ip_farm" "$BODY" || fail "csv has ip_farm"
[ "$(get "/v1/billing/days/$T/export.csv" "$ANN")" = "403" ] || fail "advertiser must not export csv"

say "board and balances after close"
[ "$(get /v1/board "$OPS")" = "200" ] || fail "board after close"
[ "$(J .settledCents)" = "820" ] || fail "board settled after close: $(J .settledCents)"
[ "$(J .reservedCents)" = "0" ] || fail "board reserved after close: $(J .reservedCents)"
[ "$(J .declinedCents)" = "100" ] || fail "board declined after close: $(J .declinedCents)"
[ "$(J .acts)" = "1" ] || fail "board acts: $(J .acts)"
get /v1/advertiser "$ANN" >/dev/null
[ "$(J .balanceCents)" = "480" ] || fail "ann final balance: $(J .balanceCents)"
[ "$(J .reservedCents)" = "0" ] || fail "ann final reserved: $(J .reservedCents)"
get /v1/advertiser "$BEN" >/dev/null
[ "$(J .balanceCents)" = "50" ] || fail "ben final balance: $(J .balanceCents)"
[ "$(J .reservedCents)" = "0" ] || fail "ben final reserved: $(J .reservedCents)"

printf '\nPASS 095-rtb-antifraud\n'
