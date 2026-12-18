#!/usr/bin/env bash
# 100-pharmacy-network: pharmacy branches keep stock lots with DataMatrix
# marking codes, pharmacists enter prescriptions and accept returns. Go Labeler
# checks GTIN/expiry and claims in Redis KV, Python Dispenser calls the external
# Manufacturer service and computes coverage/copay, Node records dispenses and
# mails patients; Python Returner asks the Manufacturer for an RMA and Node
# restocks the lot. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8103
LABELER_PORT=8104
DISPENSER_PORT=8105
RETURNER_PORT=8106
MOCK_PORT=9096
BASE="http://localhost:$PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-100-body.json
LOG=/tmp/arcod-100.log
MOCKLOG=/tmp/arcod-100-mock.log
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
wait_rx() {
  local id="$1" want="$2" state=""
  for _ in $(seq 1 120); do
    get "/v1/prescriptions/$id" "$ANN" >/dev/null
    state="$(J .state)"
    if [ "$state" = "$want" ]; then return 0; fi
    if [ "$state" != "pending" ]; then fail "prescription $id became $state, wanted $want: $(cat "$BODY")"; fi
    sleep 1
  done
  fail "prescription $id stayed pending, wanted $want"
}
wait_return() {
  local id="$1" want="$2" state=""
  for _ in $(seq 1 120); do
    get "/v1/returns/$id" "$ANN" >/dev/null
    state="$(J .state)"
    if [ "$state" = "$want" ]; then return 0; fi
    if [ "$state" != "pending" ]; then fail "return $id became $state, wanted $want: $(cat "$BODY")"; fi
    sleep 1
  done
  fail "return $id stayed pending, wanted $want"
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

say "manufacturer mock on :$MOCK_PORT"
node mocks/manufacturer.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
wait_health "$MOCK/health" "manufacturer mock"

say "run (Api 8103, Labeler 8104, Dispenser 8105, Returner 8106)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$LABELER_PORT/v1/ping" "labeler (go)"
wait_health "http://localhost:$DISPENSER_PORT/v1/ping" "dispenser (python)"
wait_health "http://localhost:$RETURNER_PORT/v1/ping" "returner (python)"

ANN="$(token ann)"
DAN="$(token dan)"
BEN="$(token ben)"
[ -n "$ANN" ] && [ -n "$DAN" ] && [ -n "$BEN" ] || fail "keycloak tokens"

say "auth, branches and drugs"
[ "$(post /v1/branches none '{}')" = "401" ] || fail "anonymous registerBranch must be 401"
[ "$(get /v1/branches none)" = "401" ] || fail "anonymous branches must be 401"
[ "$(post /v1/branches "$ANN" '{"name":"Central","code":"CEN","city":"Moscow"}')" = "403" ] || fail "pharmacist registerBranch must be 403"
[ "$(post /v1/branches "$BEN" '{"name":"Central","code":"CEN","city":"Moscow"}')" = "201" ] || fail "register CEN: $(cat "$BODY")"
B1="$(J .id)"
[ "$(J .code)" = "CEN" ] && [ "$(J .city)" = "Moscow" ] && [ "$(J .dispensed)" = "0" ] || fail "CEN body: $(cat "$BODY")"
[ "$(post /v1/branches "$BEN" '{"name":"North","code":"NOR","city":"Saint Petersburg"}')" = "201" ] || fail "register NOR: $(cat "$BODY")"
B2="$(J .id)"
[ "$(post /v1/branches "$BEN" '{"name":"Dup","code":"CEN","city":"Tver"}')" = "409" ] || fail "duplicate branch code must be 409"
[ "$(post /v1/branches "$BEN" '{"name":"Bad","code":"XX","city":"Tver"}')" = "400" ] || fail "bad branch code must be 400"
[ "$(post /v1/drugs "$ANN" '{"sku":"MED-001","gtin":"04607034021238","name":"Amoxicillin","priceCents":1200,"insuranceCovered":true}')" = "403" ] || fail "pharmacist registerDrug must be 403"
reg_drug() {
  local sku="$1" name="$2" price="$3" covered="$4" data http
  data="$(jq -nc --arg s "$sku" --arg n "$name" --argjson p "$price" --argjson c "$covered" '{sku:$s,gtin:"04607034021238",name:$n,priceCents:$p,insuranceCovered:$c}')"
  http="$(post /v1/drugs "$BEN" "$data")"
  [ "$http" = "201" ] || fail "registerDrug $sku answered $http: $(cat "$BODY")"
}
reg_drug "MED-001" "Amoxicillin 500" 1200 true
[ "$(J .sku)" = "MED-001" ] && [ "$(J .gtin)" = "04607034021238" ] && [ "$(J .insuranceCovered)" = "true" ] || fail "MED-001 body: $(cat "$BODY")"
reg_drug "MED-002" "Vitamin D" 900 false
reg_drug "MED-003" "Counterfeit Test" 1500 true
reg_drug "MED-004" "Broken Label" 500 false
[ "$(post /v1/drugs "$BEN" '{"sku":"MED-001","gtin":"04607034021238","name":"Dup","priceCents":100,"insuranceCovered":true}')" = "409" ] || fail "duplicate sku must be 409"
[ "$(post /v1/drugs "$BEN" '{"sku":"MED-009","gtin":"04607034021239","name":"BadGTIN","priceCents":100,"insuranceCovered":true}')" = "400" ] || fail "bad GTIN check digit must be 400"
[ "$(get /v1/branches "$ANN")" = "200" ] && [ "$(J 'length')" = "2" ] || fail "branch list: $(cat "$BODY")"
[ "$(get /v1/drugs "$ANN")" = "200" ] && [ "$(J 'length')" = "4" ] || fail "drug list: $(cat "$BODY")"
[ "$(get "/v1/branches/$B1" "$DAN")" = "200" ] && [ "$(J .code)" = "CEN" ] || fail "branch read"

say "stock lots with marking codes"
add_stock() {
  local branch="$1" sku="$2" batch="$3" code="$4" exp="$5" qty="$6" data http
  data="$(jq -nc --arg k "$sku" --arg b "$batch" --arg c "$code" --arg e "$exp" --argjson q "$qty" '{drugSku:$k,batchNo:$b,markingCode:$c,expiresOn:$e,qty:$q}')"
  http="$(post "/v1/branches/$branch/stock" "$ANN" "$data")"
  [ "$http" = "201" ] || fail "addStock $sku/$batch answered $http: $(cat "$BODY")"
}
[ "$(post "/v1/branches/$B1/stock" "$BEN" '{"drugSku":"MED-001","batchNo":"B-2027-01","markingCode":"010460703402123821SN0001","expiresOn":"2027-06-30","qty":5}')" = "403" ] || fail "admin addStock must be 403"
add_stock "$B1" "MED-001" "B-2027-01" "010460703402123821SN0001" "2027-06-30" 5
L1="$(J .id)"
[ "$(J .gtin)" = "04607034021238" ] && [ "$(J .state)" = "available" ] && [ "$(J .qty)" = "5" ] || fail "L1 body: $(cat "$BODY")"
add_stock "$B1" "MED-002" "B-2027-02" "010460703402123821SN0002" "2027-12-31" 4
add_stock "$B1" "MED-003" "FAKE-01" "010460703402123821SN0003" "2027-12-31" 2
add_stock "$B1" "MED-004" "B-2027-04" "010460703402123921SN0004" "2027-12-31" 1
add_stock "$B2" "MED-001" "B-2028-01" "010460703402123821SN0005" "2028-01-31" 3
add_stock "$B2" "MED-002" "B-2025-01" "010460703402123821SN0006" "2025-12-31" 5
[ "$(post "/v1/branches/$B1/stock" "$ANN" '{"drugSku":"MED-001","batchNo":"B-2027-99","markingCode":"010460703402123821SN0001","expiresOn":"2027-06-30","qty":1}')" = "409" ] || fail "duplicate marking code must be 409"
[ "$(post "/v1/branches/$B1/stock" "$ANN" '{"drugSku":"MED-999","batchNo":"B-2027-05","markingCode":"010460703402123821SN0007","expiresOn":"2027-06-30","qty":1}')" = "404" ] || fail "unknown drug stock must be 404"
[ "$(post "/v1/branches/$B1/stock" "$ANN" '{"drugSku":"MED-001","batchNo":"B-2027-06","markingCode":"010460703402123821SN0008","expiresOn":"2027-06-30","qty":0}')" = "400" ] || fail "zero stock qty must be 400"
[ "$(post /v1/prescriptions "$BEN" '{"branchId":"x","number":"RX-0099","patientEmail":"p@patient.test","drugSku":"MED-001","quantity":1,"doctor":"Dr X"}')" = "403" ] || fail "admin createPrescription must be 403"

say "presumably valid prescriptions: marking code, expiry and stock"
submit_rx() {
  local tok="$1" branch="$2" num="$3" email="$4" sku="$5" qty="$6" doc="$7" data http
  data="$(jq -nc --arg b "$branch" --arg n "$num" --arg e "$email" --arg k "$sku" --argjson q "$qty" --arg d "$doc" '{branchId:$b,number:$n,patientEmail:$e,drugSku:$k,quantity:$q,doctor:$d}')"
  http="$(post /v1/prescriptions "$tok" "$data")"
  [ "$http" = "201" ] || fail "createPrescription $num answered $http: $(cat "$BODY")"
  RX="$(J .prescriptionId)"
}
[ "$(post /v1/prescriptions "$ANN" '{"branchId":"'"$B1"'","number":"RX-0098","patientEmail":"bad","drugSku":"MED-001","quantity":1,"doctor":"Dr A"}')" = "400" ] || fail "bad patient email must be 400"

say "P1: covered drug, 2 packs"
submit_rx "$ANN" "$B1" "RX-0001" "p1@patient.test" "MED-001" 2 "Dr A"
P1="$RX"
[ "$(post /v1/prescriptions "$ANN" '{"branchId":"'"$B1"'","number":"RX-0001","patientEmail":"p1@patient.test","drugSku":"MED-001","quantity":2,"doctor":"Dr A"}')" = "409" ] || fail "duplicate prescription number must be 409"
wait_rx "$P1" dispensed
[ "$(J .reason)" = "ok" ] && [ "$(J .batchNo)" = "B-2027-01" ] && [ "$(J .verifyNo)" = "V-0001" ] && [ "$(J .totalCents)" = "2400" ] && [ "$(J .rebateCents)" = "50" ] && [ "$(J .coveredCents)" = "1410" ] && [ "$(J .copayCents)" = "940" ] && [ "$(J .labelKey)" = "labels/$P1.csv" ] || fail "P1: $(cat "$BODY")"

say "P2: branch NOR, covered drug, 3 packs"
submit_rx "$DAN" "$B2" "RX-0002" "p2@patient.test" "MED-001" 3 "Dr B"
P2="$RX"
wait_rx "$P2" dispensed
[ "$(J .batchNo)" = "B-2028-01" ] && [ "$(J .verifyNo)" = "V-0002" ] && [ "$(J .totalCents)" = "3600" ] && [ "$(J .rebateCents)" = "75" ] && [ "$(J .coveredCents)" = "2115" ] && [ "$(J .copayCents)" = "1410" ] || fail "P2: $(cat "$BODY")"

say "P3: not covered drug, full copay"
submit_rx "$ANN" "$B1" "RX-0003" "p3@patient.test" "MED-002" 4 "Dr C"
P3="$RX"
wait_rx "$P3" dispensed
[ "$(J .batchNo)" = "B-2027-02" ] && [ "$(J .verifyNo)" = "V-0003" ] && [ "$(J .totalCents)" = "3600" ] && [ "$(J .rebateCents)" = "100" ] && [ "$(J .coveredCents)" = "0" ] && [ "$(J .copayCents)" = "3500" ] || fail "P3: $(cat "$BODY")"

say "P4: out of stock after P1"
submit_rx "$ANN" "$B1" "RX-0004" "p4@patient.test" "MED-001" 4 "Dr A"
P4="$RX"
wait_rx "$P4" rejected
[ "$(J .reason)" = "out_of_stock" ] && [ "$(J .batchNo)" = "" ] && [ "$(J .labelKey)" = "" ] || fail "P4: $(cat "$BODY")"

say "P5: expired lot"
submit_rx "$DAN" "$B2" "RX-0005" "p5@patient.test" "MED-002" 2 "Dr B"
P5="$RX"
wait_rx "$P5" rejected
[ "$(J .reason)" = "expired" ] && [ "$(J .batchNo)" = "" ] || fail "P5: $(cat "$BODY")"

say "P6: manufacturer rejects the fake batch"
submit_rx "$ANN" "$B1" "RX-0006" "p6@patient.test" "MED-003" 2 "Dr C"
P6="$RX"
wait_rx "$P6" rejected
[ "$(J .reason)" = "counterfeit" ] && [ "$(J .batchNo)" = "" ] && [ "$(J .labelKey)" = "" ] || fail "P6: $(cat "$BODY")"

say "P7: marking code GTIN check digit invalid"
submit_rx "$ANN" "$B1" "RX-0007" "p7@patient.test" "MED-004" 1 "Dr C"
P7="$RX"
wait_rx "$P7" rejected
[ "$(J .reason)" = "invalid_gtin" ] && [ "$(J .batchNo)" = "" ] || fail "P7: $(cat "$BODY")"

say "labels, mail and manufacturer verification calls"
[ "$(get "/v1/prescriptions/$P1/label.csv" "$ANN")" = "200" ] || fail "P1 label download"
grep -q "prescriptionId,number,patientEmail,branchCode" "$BODY" || fail "label header"
grep -q "$P1" "$BODY" && grep -q "RX-0001" "$BODY" && grep -q "p1@patient.test" "$BODY" && grep -q "CEN" "$BODY" && grep -q "V-0001" "$BODY" && grep -q ",940" "$BODY" || fail "label row: $(cat "$BODY")"
[ "$(get "/v1/prescriptions/$P4/label.csv" "$ANN")" = "404" ] || fail "rejected label must be 404"
[ "$(mail_count "Prescription dispensed")" = "3" ] || fail "expected 3 dispensed mails, got $(mail_count "Prescription dispensed")"
[ "$(mail_count "Prescription rejected")" = "4" ] || fail "expected 4 rejected mails, got $(mail_count "Prescription rejected")"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .verifyCalls)" = "4" ] && [ "$(J .rebateCents)" = "225" ] && [ "$(J .rmaCalls)" = "0" ] || fail "manufacturer stats after dispense: $(cat "$BODY")"

say "returns: approved RMA restocks, opened pack is refused"
[ "$(post "/v1/prescriptions/$P1/returns" "$BEN" '{"reason":"sealed_damage"}')" = "403" ] || fail "return role check must be 403"
[ "$(post "/v1/prescriptions/$P1/returns" "$ANN" '{"reason":"stolen"}')" = "400" ] || fail "bad return reason must be 400"
[ "$(post "/v1/prescriptions/$P4/returns" "$ANN" '{"reason":"sealed_damage"}')" = "409" ] || fail "return of rejected prescription must be 409"
[ "$(post "/v1/prescriptions/missing/returns" "$ANN" '{"reason":"sealed_damage"}')" = "404" ] || fail "return of missing prescription must be 404"
[ "$(post "/v1/prescriptions/$P1/returns" "$ANN" '{"reason":"sealed_damage"}')" = "201" ] || fail "R1 create: $(cat "$BODY")"
R1="$(J .returnId)"
wait_return "$R1" approved
[ "$(J .rmaNo)" = "RMA-0001" ] && [ "$(J .creditCents)" = "120" ] && [ "$(J .actKey)" = "returns/$R1.csv" ] || fail "R1: $(cat "$BODY")"
[ "$(post "/v1/prescriptions/$P1/returns" "$ANN" '{"reason":"sealed_damage"}')" = "409" ] || fail "second return must be 409"
[ "$(get "/v1/prescriptions/$P1" "$ANN")" = "200" ] && [ "$(J .state)" = "returned" ] && [ "$(J .copayCents)" = "940" ] || fail "P1 after return: $(cat "$BODY")"
[ "$(post "/v1/prescriptions/$P2/returns" "$DAN" '{"reason":"opened"}')" = "201" ] || fail "R2 create: $(cat "$BODY")"
R2="$(J .returnId)"
wait_return "$R2" rejected
[ "$(J .rmaNo)" = "" ] && [ "$(J .creditCents)" = "0" ] || fail "R2: $(cat "$BODY")"
[ "$(get "/v1/prescriptions/$P2" "$DAN")" = "200" ] && [ "$(J .state)" = "dispensed" ] || fail "P2 must stay dispensed: $(cat "$BODY")"

say "return act CSV and decision mail"
[ "$(get "/v1/returns/$R1/act.csv" "$BEN")" = "200" ] || fail "R1 act download"
grep -q "returnId,prescriptionId,number,patientEmail" "$BODY" || fail "act header"
grep -q "$R1" "$BODY" && grep -q "RX-0001" "$BODY" && grep -q "sealed_damage" "$BODY" && grep -q "RMA-0001" "$BODY" && grep -q "yes,120" "$BODY" || fail "R1 act row: $(cat "$BODY")"
[ "$(get "/v1/returns/$R2/act.csv" "$ANN")" = "200" ] || fail "R2 act download"
grep -q "opened" "$BODY" && grep -q "no,0" "$BODY" || fail "R2 act row: $(cat "$BODY")"
[ "$(mail_count "Return approved")" = "1" ] || fail "expected 1 approved return mail, got $(mail_count "Return approved")"
[ "$(mail_count "Return rejected")" = "1" ] || fail "expected 1 rejected return mail, got $(mail_count "Return rejected")"
curl -sS "$MOCK/stats" -o "$BODY"
[ "$(J .rmaCalls)" = "2" ] && [ "$(J .creditCents)" = "120" ] && [ "$(J .verifyCalls)" = "4" ] || fail "manufacturer stats after returns: $(cat "$BODY")"

say "branch counters, stock restock and board"
[ "$(get "/v1/branches/$B1" "$BEN")" = "200" ] && [ "$(J .dispensed)" = "2" ] && [ "$(J .returned)" = "1" ] && [ "$(J .copayCents)" = "4440" ] && [ "$(J .coveredCents)" = "1410" ] || fail "CEN counters: $(cat "$BODY")"
[ "$(get "/v1/branches/$B2" "$BEN")" = "200" ] && [ "$(J .dispensed)" = "1" ] && [ "$(J .returned)" = "0" ] && [ "$(J .copayCents)" = "1410" ] && [ "$(J .coveredCents)" = "2115" ] || fail "NOR counters: $(cat "$BODY")"
[ "$(get /v1/board "$ANN")" = "403" ] || fail "pharmacist board must be 403"
[ "$(get /v1/board "$BEN")" = "200" ] || fail "board"
[ "$(J .branches)" = "2" ] && [ "$(J .drugs)" = "4" ] && [ "$(J .prescriptions)" = "7" ] && [ "$(J .dispensed)" = "2" ] && [ "$(J .returned)" = "1" ] && [ "$(J .rejected)" = "4" ] && [ "$(J .dispenseRows)" = "3" ] && [ "$(J .returnRequests)" = "2" ] && [ "$(J .returnsApproved)" = "1" ] && [ "$(J .copayCents)" = "5850" ] && [ "$(J .coveredCents)" = "3525" ] && [ "$(J .rebateCents)" = "225" ] && [ "$(J .returnCreditCents)" = "120" ] && [ "$(J .dispenseMetrics)" = "3" ] && [ "$(J .returnMetrics)" = "2" ] || fail "board: $(cat "$BODY")"

printf "\nPASS: 100-pharmacy-network (2 branches, 4 drugs, 7 prescriptions: 3 dispense rows (1 returned) / 4 rejected, 2 returns: 1 approved, 5850 copay cents, 3525 covered cents, 3 dispense + 2 return metrics, 4 verify + 2 RMA calls)\n"
