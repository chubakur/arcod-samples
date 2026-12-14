#!/usr/bin/env bash
# 091-rf-spectrum-auction: the regulator opens an auction with three blocks,
# licensed operators bid, Node freezes the register snapshot to S3, the Go
# guard checks blocks/incumbents/mutual interference, Python clears the
# second-price auction and writes awards + CSV, Node records licences,
# registers them with the national registry mock, mails each winner and writes
# the ClickHouse metrics.
# Seven systems: PostgreSQL, Redis (queue), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the radio-registry mock (its own compose container).
set -euo pipefail
cd "$(dirname "$0")"

PORT=8090
GUARD_PORT=8091
PRICER_PORT=8092
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-091-body.json
LOG=/tmp/arcod-091.log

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
wait_awarded() {
  local id="$1" who="$2" state=""
  for _ in $(seq 1 180); do
    get "/v1/auctions/$id" "$who" >/dev/null 2>&1 || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "awarded" ] && { printf '%s' "$state"; return 0; }
    sleep 1
  done
  cat "$BODY" >&2 || true
  fail "auction $id never became awarded"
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

say "run (Api 8090, Guard 8091, Pricer 8092, registry mock 9095)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$GUARD_PORT/v1/ping" "guard (go)"
wait_health "http://localhost:$PRICER_PORT/v1/ping" "pricer (python)"
wait_health "http://localhost:9095/healthz" "registry mock"

R="$(token reg1)"
B1="$(token bid1)"
B2="$(token bid2)"
A="$(token aud1)"
[ -n "$R" ] && [ -n "$B1" ] && [ -n "$B2" ] && [ -n "$A" ] || fail "keycloak tokens"

say "auth boundaries"
[ "$(get_anon /v1/board)" = "401" ] || fail "anonymous board must be 401"
[ "$(post /v1/auctions "$B1" '{"title":"Nope","region":"north","closesAt":"2026-12-20T18:00:00Z"}')" = "403" ] || fail "bidder must not open an auction"
[ "$(post /v1/auctions "$R" '{"title":"North 470 band auction","region":"north","closesAt":"2026-12-20T18:00:00Z"}')" = "201" ] || fail "create auction"
AUCTION="$(J .id)"

say "three lots"
code="$(post "/v1/auctions/$AUCTION/lots" "$R" '{"blockCode":"470-476","lowMhz":470,"highMhz":476,"reserveCents":100000}')"
[ "$code" = "201" ] || fail "lot A: $code"
LOT_A="$(J .id)"
code="$(post "/v1/auctions/$AUCTION/lots" "$R" '{"blockCode":"476-482","lowMhz":476,"highMhz":482,"reserveCents":50000}')"
[ "$code" = "201" ] || fail "lot B: $code"
LOT_B="$(J .id)"
code="$(post "/v1/auctions/$AUCTION/lots" "$R" '{"blockCode":"490-496","lowMhz":490,"highMhz":496,"reserveCents":80000}')"
[ "$code" = "201" ] || fail "lot C: $code"
LOT_C="$(J .id)"
[ "$(post "/v1/auctions/$AUCTION/lots" "$R" '{"blockCode":"470-476","lowMhz":470,"highMhz":476,"reserveCents":100000}')" = "409" ] || fail "duplicate block must be 409"

say "bids and bid boundaries"
[ "$(post "/v1/lots/$LOT_A/bids" "$R" '{"centerMhz":472,"bandwidthMhz":4,"amountCents":150000}')" = "403" ] || fail "regulator must not bid"
[ "$(post "/v1/lots/$LOT_A/bids" "$B1" '{"centerMhz":472,"bandwidthMhz":4,"amountCents":50000}')" = "400" ] || fail "below reserve must be 400"
[ "$(post "/v1/lots/$LOT_A/bids" "$B1" '{"centerMhz":474,"bandwidthMhz":6,"amountCents":150000}')" = "400" ] || fail "band outside block must be 400"
code="$(post "/v1/lots/$LOT_A/bids" "$B1" '{"centerMhz":472,"bandwidthMhz":4,"amountCents":150000}')"
[ "$code" = "201" ] || fail "bid1 lot A: $code"
[ "$(post "/v1/lots/$LOT_A/bids" "$B1" '{"centerMhz":472,"bandwidthMhz":4,"amountCents":150000}')" = "409" ] || fail "second bid by the same bidder must be 409"
# bid2 on A overlaps incumbent NORD-1 [475,477] -> disqualified by Go
code="$(post "/v1/lots/$LOT_A/bids" "$B2" '{"centerMhz":475,"bandwidthMhz":2,"amountCents":180000}')"
[ "$code" = "201" ] || fail "bid2 lot A: $code"
# lot B has two clean valid bids -> Vickrey second price
code="$(post "/v1/lots/$LOT_B/bids" "$B1" '{"centerMhz":478,"bandwidthMhz":2,"amountCents":90000}')"
[ "$code" = "201" ] || fail "bid1 lot B: $code"
code="$(post "/v1/lots/$LOT_B/bids" "$B2" '{"centerMhz":480,"bandwidthMhz":2,"amountCents":120000}')"
[ "$code" = "201" ] || fail "bid2 lot B: $code"

say "close auction -> Guard -> Pricer -> Node finalize"
code="$(post "/v1/auctions/$AUCTION/close" "$R" '{}')"
[ "$code" = "200" ] || fail "close auction: $code"
[ "$(J .state)" = "checking" ] || fail "auction must be checking after close"
[ "$(wait_awarded "$AUCTION" "$A")" = "awarded" ] || fail "auction not awarded"

say "licences and Vickrey clearing"
[ "$(get /v1/board "$A")" = "200" ] || fail "board"
[ "$(J .auctions)" = "1" ] || fail "board auctions"
[ "$(J .lots)" = "3" ] || fail "board lots"
[ "$(J .bids)" = "4" ] || fail "board bids"
[ "$(J .licenses)" = "2" ] || fail "board licenses"
[ "$(J .totalCents)" = "190000" ] || fail "board totalCents (100000 reserve + 90000 second price)"
[ "$(J .metrics)" = "2" ] || fail "board metrics"

say "clearing CSV from Python via S3"
[ "$(get "/v1/auctions/$AUCTION/clearing.csv" "$A")" = "200" ] || fail "clearing csv"
grep -q '470-476,awarded,bid1@spectrum.test,100000,20000' "$BODY" || fail "lot A clearing row"
grep -q '476-482,awarded,bid2@spectrum.test,90000,18000' "$BODY" || fail "lot B second-price row"
grep -q '490-496,unsold,,0,0' "$BODY" || fail "lot C unsold row"

say "national registry and mail"
curl -s http://localhost:9095/v1/licenses -o "$BODY"
[ "$(jq '.licenses | length' "$BODY")" = "2" ] || fail "two registry licences"
[ "$(jq '[.licenses[] | select(.blockCode=="476-482")][0].holder' "$BODY")" = '"bid2@spectrum.test"' ] || fail "lot B holder"
[ "$(mail_count 'Spectrum licence')" = "2" ] || fail "winner mails"

say "PASS"
