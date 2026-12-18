#!/usr/bin/env bash
# 102-museum-loans: admins catalog artworks (MySQL), registrars request
# exhibition loans with a crate temperature. Node Api validates and snapshots to
# S3; Go Conservator re-checks availability, fragile travel limits and the
# climate corridor in Redis KV; Python Actuary asks the external Insurer for
# risk basis points, computes premium and tax, writes the policy CSV and
# LoanMetric in ClickHouse; a Node job records the InsurancePolicy row and
# mails the borrower. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8116
CONSERVATOR_PORT=8117
ACTUARY_PORT=8118
MOCK_PORT=9098
BASE="http://localhost:$PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-102-body.json
LOG=/tmp/arcod-102.log
MOCKLOG=/tmp/arcod-102-mock.log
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
wait_loan() {
  local id="$1" want="$2" state=""
  for _ in $(seq 1 120); do
    get "/v1/loans/$id" "$ANN" >/dev/null
    state="$(J .state)"
    if [ "$state" = "$want" ]; then return 0; fi
    if [ "$state" != "pending" ]; then fail "loan $id became $state, wanted $want: $(cat "$BODY")"; fi
    sleep 1
  done
  fail "loan $id stayed pending, wanted $want"
}
wait_artifact() {
  local code="$1" expr="$2" value=""
  for _ in $(seq 1 60); do
    get "/v1/artifacts/$code" "$ANN" >/dev/null
    value="$(J "$expr")"
    [ "$value" = "$3" ] && return 0
    sleep 0.5
  done
  fail "artifact $code $expr is $value, wanted $3: $(cat "$BODY")"
}
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 220 >&2 || true
    tail -100 "$LOG" >&2 || true
  fi
  [ -n "$RUN_PID" ] && kill "$RUN_PID" >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2; exit 1' ERR

say "stop the previous stack and start from a clean build"
cleanup
rm -rf .arcod

say "check and build"
arcod_run check . >/dev/null
arcod_run build --impl . >/dev/null

say "insurer mock on :$MOCK_PORT"
node mocks/insurer.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "insurer mock"

say "run (Api 8116, Conservator 8117, Actuary 8118)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$CONSERVATOR_PORT/v1/ping" "conservator (go)"
wait_health "http://localhost:$ACTUARY_PORT/v1/ping" "actuary (python)"

ANN="$(token ann)"
DAN="$(token dan)"
BEN="$(token ben)"
[ -n "$ANN" ] && [ -n "$DAN" ] && [ -n "$BEN" ] || fail "keycloak tokens"

say "auth and artifacts"
[ "$(get /v1/artifacts none)" = "401" ] || fail "anonymous artifacts must be 401"
[ "$(post /v1/artifacts none '{}')" = "401" ] || fail "anonymous registerArtifact must be 401"
reg_art() {
  local code="$1" title="$2" artist="$3" value="$4" fragile="$5" climate="$6" min="$7" max="$8" data http
  data="$(jq -nc --arg c "$code" --arg t "$title" --arg a "$artist" --argjson v "$value" --argjson f "$fragile" --argjson cl "$climate" --argjson mi "$min" --argjson ma "$max" '{code:$c,title:$t,artist:$a,valueCents:$v,fragile:$f,requiresClimate:$cl,minTempC:$mi,maxTempC:$ma}')"
  http="$(post /v1/artifacts "$BEN" "$data")"
  [ "$http" = "201" ] || fail "registerArtifact $code answered $http: $(cat "$BODY")"
  ART="$(J .id)"
}
[ "$(post /v1/artifacts "$ANN" '{}')" = "403" ] || fail "registrar registerArtifact must be 403"
[ "$(post /v1/artifacts "$BEN" '{"code":"BAD","title":"Bad","artist":"X","valueCents":1000,"fragile":false,"requiresClimate":false,"minTempC":0,"maxTempC":10}')" = "400" ] || fail "bad artifact code must be 400"
[ "$(post /v1/artifacts "$BEN" '{"code":"ART-009","title":"Bad","artist":"X","valueCents":1000,"fragile":false,"requiresClimate":true,"minTempC":24,"maxTempC":18}')" = "400" ] || fail "min >= max temp must be 400"
[ "$(post /v1/artifacts "$BEN" '{"code":"ART-009","title":"Bad","artist":"X","valueCents":100,"fragile":false,"requiresClimate":false,"minTempC":0,"maxTempC":10}')" = "400" ] || fail "too small value must be 400"
reg_art "ART-001" "Starry Night Study" "V. van Gogh" 5000000 false true 16 24
ART1_ID="$ART"
[ "$(J .code)" = "ART-001" ] && [ "$(J .available)" = "true" ] && [ "$(J .valueCents)" = "5000000" ] || fail "ART-001 body: $(cat "$BODY")"
reg_art "ART-002" "Porcelain Vase" "Meissen" 800000 true true 18 22
ART2_ID="$ART"
reg_art "ART-003" "Bronze Bust" "Rodin" 1200000 false false 0 40
ART3_ID="$ART"
[ "$(post /v1/artifacts "$BEN" '{"code":"ART-001","title":"Dup","artist":"X","valueCents":5000000,"fragile":false,"requiresClimate":true,"minTempC":16,"maxTempC":24}')" = "409" ] || fail "duplicate artifact code must be 409"
[ "$(get /v1/artifacts "$ANN")" = "200" ] && [ "$(J 'length')" = "3" ] || fail "artifact list: $(cat "$BODY")"
[ "$(get /v1/artifacts/ART-001 "$DAN")" = "200" ] && [ "$(J .title)" = "Starry Night Study" ] || fail "artifact read ART-001"
[ "$(get /v1/artifacts/ART-999 "$ANN")" = "404" ] || fail "missing artifact must be 404"

say "retire ART-003"
[ "$(post "/v1/artifacts/$ART3_ID/retire" "$ANN" '{}')" = "403" ] || fail "registrar retire must be 403"
[ "$(post "/v1/artifacts/$ART3_ID/retire" "$BEN" '{}')" = "200" ] || fail "retire ART-003: $(cat "$BODY")"
[ "$(J .available)" = "false" ] || fail "ART-003 must be retired: $(cat "$BODY")"
[ "$(post "/v1/artifacts/$ART3_ID/retire" "$BEN" '{}')" = "409" ] || fail "retiring twice must be 409"
[ "$(post "/v1/artifacts/missing/retire" "$BEN" '{}')" = "404" ] || fail "retiring missing artifact must be 404"

say "loans: validation and availability"
request_loan() {
  local tok="$1" number="$2" email="$3" name="$4" code="$5" city="$6" km="$7" days="$8" temp="$9" data http
  data="$(jq -nc --arg n "$number" --arg e "$email" --arg b "$name" --arg c "$code" --arg d "$city" --argjson k "$km" --argjson da "$days" --argjson te "$temp" '{number:$n,borrowerEmail:$e,borrowerName:$b,artifactCode:$c,destinationCity:$d,distanceKm:$k,days:$da,crateTempC:$te}')"
  http="$(post /v1/loans "$tok" "$data")"
  [ "$http" = "201" ] || fail "requestLoan $number answered $http: $(cat "$BODY")"
  LOAN="$(J .loanId)"
}
[ "$(post /v1/loans "$BEN" '{}')" = "403" ] || fail "admin requestLoan must be 403"
[ "$(post /v1/loans "$ANN" '{"number":"LOAN-0000","borrowerEmail":"x@borrower.test","borrowerName":"Bad","artifactCode":"ART-999","destinationCity":"Paris","distanceKm":10,"days":2,"crateTempC":20}')" = "400" ] || fail "unknown artifact must be 400"
[ "$(post /v1/loans "$ANN" '{"number":"LOAN-0099","borrowerEmail":"bad","borrowerName":"Bad","artifactCode":"ART-001","destinationCity":"Paris","distanceKm":10,"days":2,"crateTempC":20}')" = "400" ] || fail "bad email must be 400"
[ "$(post /v1/loans "$ANN" '{"number":"LOAN-0099","borrowerEmail":"x@borrower.test","borrowerName":"Bad","artifactCode":"ART-001","destinationCity":"Paris","distanceKm":10,"days":0,"crateTempC":20}')" = "400" ] || fail "zero days must be 400"
[ "$(post /v1/loans "$ANN" '{"number":"LOAN-0005","borrowerEmail":"eve@borrower.test","borrowerName":"Eve","artifactCode":"ART-003","destinationCity":"Paris","distanceKm":100,"days":5,"crateTempC":20}')" = "409" ] || fail "loan of retired artifact must be 409"

say "L1: ART-001 -> Paris, 450 km, 20 days, 20C"
request_loan "$ANN" "LOAN-0001" "alice@borrower.test" "Alice" "ART-001" "Paris" 450 20 20
O1="$LOAN"
wait_loan "$O1" insured
[ "$(J .artifactCode)" = "ART-001" ] && [ "$(J .destinationCity)" = "Paris" ] || fail "L1 body: $(cat "$BODY")"
[ "$(J .coverageCents)" = "5000000" ] && [ "$(J .premiumCents)" = "202000" ] && [ "$(J .taxCents)" = "40400" ] && [ "$(J .totalCents)" = "242400" ] && [ "$(J .policyNo)" = "POL-LOAN-0001" ] || fail "L1 policy: $(cat "$BODY")"
[ "$(J .policyCsvKey)" = "policies/$O1.csv" ] && [ "$(J .policyKey)" = "policies/$O1.json" ] || fail "L1 keys: $(cat "$BODY")"
[ "$(post /v1/loans "$ANN" '{"number":"LOAN-0001","borrowerEmail":"alice@borrower.test","borrowerName":"Alice","artifactCode":"ART-001","destinationCity":"Paris","distanceKm":450,"days":20,"crateTempC":20}')" = "409" ] || fail "duplicate loan number must be 409"

say "L2: ART-002 (fragile) -> Vienna, 300 km, 10 days, 20C"
request_loan "$DAN" "LOAN-0002" "bob@borrower.test" "Bob" "ART-002" "Vienna" 300 10 20
O2="$LOAN"
wait_loan "$O2" insured
[ "$(J .artifactCode)" = "ART-002" ] && [ "$(J .coverageCents)" = "800000" ] && [ "$(J .premiumCents)" = "73900" ] && [ "$(J .taxCents)" = "14780" ] && [ "$(J .totalCents)" = "88680" ] && [ "$(J .policyNo)" = "POL-LOAN-0002" ] || fail "L2 policy: $(cat "$BODY")"

say "L3: fragile vase for 45 days (Go Conservator rejects)"
request_loan "$ANN" "LOAN-0003" "carol@borrower.test" "Carol" "ART-002" "Rome" 300 45 20
O3="$LOAN"
wait_loan "$O3" rejected
[ "$(J .reason)" = "fragile_too_long" ] && [ "$(J .totalCents)" = "0" ] && [ "$(J .policyCsvKey)" = "" ] || fail "L3: $(cat "$BODY")"

say "L4: vase crate at 25C above the climate corridor (Go Conservator rejects)"
request_loan "$ANN" "LOAN-0004" "dave@borrower.test" "Dave" "ART-002" "Vienna" 300 10 25
O4="$LOAN"
wait_loan "$O4" rejected
[ "$(J .reason)" = "climate_out_of_range" ] && [ "$(J .totalCents)" = "0" ] || fail "L4: $(cat "$BODY")"

say "policy CSV, mail and insurer calls"
[ "$(get "/v1/loans/$O1/policy.csv" "$ANN")" = "200" ] || fail "L1 policy download"
grep -q "loanId,number,policyNo,borrowerEmail,artifactCode,destinationCity,coverageCents,premiumCents,taxCents,totalCents,quoteNo" "$BODY" || fail "policy header"
grep -q "$O1,LOAN-0001,POL-LOAN-0001,alice@borrower.test,ART-001,Paris,5000000,202000,40400,242400,U-0001" "$BODY" || fail "L1 policy row: $(cat "$BODY")"
[ "$(get "/v1/loans/$O2/policy.csv" "$BEN")" = "200" ] || fail "L2 policy download"
grep -q "$O2,LOAN-0002,POL-LOAN-0002,bob@borrower.test,ART-002,Vienna,800000,73900,14780,88680,U-0002" "$BODY" || fail "L2 policy row: $(cat "$BODY")"
[ "$(get "/v1/loans/$O3/policy.csv" "$ANN")" = "404" ] || fail "rejected loan policy must be 404"
[ "$(mail_count "Loan insured")" = "2" ] || fail "expected 2 insured mails, got $(mail_count "Loan insured")"
[ "$(mail_count "Loan rejected")" = "2" ] || fail "expected 2 rejected mails, got $(mail_count "Loan rejected")"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .quoteCalls)" = "2" ] && [ "$(J .riskBpsTotal)" = "1300" ] || fail "insurer stats: $(cat "$BODY")"

say "artifact counters"
wait_artifact "ART-001" ".loans" "1"
[ "$(get /v1/artifacts/ART-001 "$ANN")" = "200" ] || fail "ART-001 read"
[ "$(J .insuredCents)" = "5000000" ] || fail "ART-001 counters: $(cat "$BODY")"
wait_artifact "ART-002" ".loans" "1"
[ "$(get /v1/artifacts/ART-002 "$ANN")" = "200" ] || fail "ART-002 read"
[ "$(J .insuredCents)" = "800000" ] || fail "ART-002 counters: $(cat "$BODY")"

say "board: SQL counters and ClickHouse metrics"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "registrar board must be 403"
[ "$(get /v1/board "$BEN")" = "200" ] || fail "board"
[ "$(J .artifacts)" = "3" ] && [ "$(J .availableArtifacts)" = "2" ] && [ "$(J .loans)" = "4" ] && [ "$(J .insured)" = "2" ] && [ "$(J .rejected)" = "2" ] && [ "$(J .policies)" = "2" ] && [ "$(J .coverageCents)" = "5800000" ] && [ "$(J .premiumCents)" = "275900" ] && [ "$(J .taxCents)" = "55180" ] && [ "$(J .totalCents)" = "331080" ] && [ "$(J .metrics)" = "4" ] && [ "$(J .insuredMetrics)" = "2" ] || fail "board: $(cat "$BODY")"

printf "\nPASS: 102-museum-loans (3 artifacts, 4 loans: 2 insured (242400 and 88680 cents), 2 rejected by Conservator (fragile_too_long/climate_out_of_range); 2 policies, 331080 cents total; 4 LoanMetric rows, 2 Insurer quotes)\n"
