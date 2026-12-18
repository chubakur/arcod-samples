#!/usr/bin/env bash
# 083-telehealth: a telehealth visit where Node books and runs the live room,
# Go reviews prescriptions against the allergy list, and Python builds the
# claim document. Six systems: Postgres, Redis (queue + kv + stream),
# MinIO/S3, Keycloak, Mailpit and the insurer/video vendor mock.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8093
PHARMACIST_PORT=8094
CLAIMS_PORT=8095
MOCK_PORT=9099
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-083-body.json
LOG=/tmp/arcod-083.log
MOCKLOG=/tmp/arcod-083-mock.log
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
  local path="$1" want="$2" status=""
  for _ in $(seq 1 120); do
    get "$path" "$ANN" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    sleep 1
  done
  fail "$path stayed $status, wanted $want"
}
ws_check() {
  local appt="$1"
  cat > /tmp/arcod-083-ws.mjs <<'JS'
const [url] = process.argv.slice(2);
const ws = new WebSocket(url);
const timer = setTimeout(() => { console.log('timeout'); process.exit(1); }, 12000);
ws.onopen = () => console.log('open');
ws.onmessage = (event) => {
  const text = String(event.data);
  if (text.includes('"type":"ready"')) { console.log('ready'); clearTimeout(timer); ws.close(); process.exit(0); }
};
ws.onerror = () => { console.log('error'); process.exit(1); };
JS
  # The token travels as ?token=, the browser path; #114 must keep it.
  local out
  out="$(node /tmp/arcod-083-ws.mjs "ws://localhost:$PORT/ws?topic=session:$appt&token=$ANN")"
  [ "$out" = "open
ready" ] || fail "websocket with ?token= said: $out"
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
pkill -f 'mocks/vendors.mjs' >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
printf "%s\n" "$CHECK_OUT" | tail -1

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "vendor mock"
node mocks/vendors.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 30); do
  curl -fsS "http://127.0.0.1:$MOCK_PORT/health" >/dev/null 2>&1 && break
  sleep 1
done

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "http://localhost:$PHARMACIST_PORT/v1/ping" "go pharmacist"
wait_health "http://localhost:$CLAIMS_PORT/v1/ping" "python claims"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + mock"

ANN="$(token ann)"
[ -n "$ANN" ] || fail "no token for ann"
# Slots must be in the future: bookAppointment refuses a past instant.
SLOT1="$(node -e "console.log(new Date(Date.now() + 2 * 86400000).toISOString())")"
SLOT2="$(node -e "console.log(new Date(Date.now() + 2 * 86400000 + 3600000).toISOString())")"

say "anonymous registration is 401"
STATUS=$(post /v1/patients none '{"name":"Anon","memberId":"M-X","plan":"basic","allergies":""}')
[ "$STATUS" = "401" ] || fail "anonymous registration answered $STATUS"

say "register a patient; a second member id is 409"
STATUS=$(post /v1/patients "$ANN" '{"name":"Ann Patient","memberId":"M-100","plan":"gold","allergies":"penicillin"}')
[ "$STATUS" = "201" ] || fail "registerPatient answered $STATUS: $(cat "$BODY")"
PATIENT="$(J .id)"
[ "$(J .plan)" = "gold" ] || fail "plan is $(J .plan)"
STATUS=$(post /v1/patients "$ANN" '{"name":"Ann Again","memberId":"M-100","plan":"gold","allergies":""}')
[ "$STATUS" = "409" ] || fail "duplicate member answered $STATUS, expected 409"
echo "patient: $PATIENT"

say "booking calls the insurer: covered with a 2500 copay"
STATUS=$(post /v1/appointments "$ANN" "{\"patientId\":\"$PATIENT\",\"slotAt\":\"$SLOT1\",\"clinicianEmail\":\"dr.house@clinic.test\",\"reason\":\"sore throat\"}")
[ "$STATUS" = "201" ] || fail "bookAppointment answered $STATUS: $(cat "$BODY")"
APPT="$(J .id)"
[ "$(J .status)" = "covered" ] || fail "appointment status $(J .status)"
[ "$(J .copayCents)" = "2500" ] || fail "copay $(J .copayCents)"
[ "$(curl -sS "http://127.0.0.1:$MOCK_PORT/stats" | jq -r .eligibility)" = "1" ] || fail "the insurer was not called once"

say "the delayed reminder mails once"
wait_status "/v1/appointments/$APPT" covered
for _ in $(seq 1 40); do
  get "/v1/appointments/$APPT" "$ANN" >/dev/null
  [ "$(J .reminderSent)" = "1" ] && break
  sleep 1
done
[ "$(J .reminderSent)" = "1" ] || fail "reminderSent stayed $(J .reminderSent)"
[ "$(mail_count 'Appointment reminder')" = "1" ] || fail "reminder mail count is $(mail_count 'Appointment reminder')"

say "a denied member is booked but cannot start a session"
STATUS=$(post /v1/patients "$ANN" '{"name":"Ben Denied","memberId":"M-DENY","plan":"basic","allergies":""}')
[ "$STATUS" = "201" ] || fail "denied patient registration answered $STATUS"
DENIED_PATIENT="$(J .id)"
STATUS=$(post /v1/appointments "$ANN" "{\"patientId\":\"$DENIED_PATIENT\",\"slotAt\":\"$SLOT2\",\"clinicianEmail\":\"dr.house@clinic.test\",\"reason\":\"cough\"}")
[ "$STATUS" = "201" ] || fail "denied booking answered $STATUS: $(cat "$BODY")"
DENIED_APPT="$(J .id)"
[ "$(J .status)" = "denied" ] || fail "denied appointment status $(J .status)"
STATUS=$(post "/v1/appointments/$DENIED_APPT/session" "$ANN" '{}')
[ "$STATUS" = "400" ] || fail "denied session start answered $STATUS, expected 400"

say "the visit starts, the video vendor mints a room, and ?token= joins the topic"
STATUS=$(post "/v1/appointments/$APPT/session" "$ANN" '{}')
[ "$STATUS" = "200" ] || fail "startSession answered $STATUS: $(cat "$BODY")"
[ "$(J .status)" = "live" ] || fail "session status $(J .status)"
grep -q 'video.telehealth.test/room/' "$BODY" || fail "no room URL: $(cat "$BODY")"
ws_check "$APPT"
echo "websocket: open with ?token="

say "ending the visit opens a claim; Python builds it and Node adjudicates it"
STATUS=$(post "/v1/appointments/$APPT/end" "$ANN" '{"notes":"Sore throat, no fever. Advised fluids and rest. Follow up in five days."}')
[ "$STATUS" = "202" ] || fail "endSession answered $STATUS: $(cat "$BODY")"
CLAIM="$(J .claimId)"
[ -n "$CLAIM" ] && [ "$CLAIM" != "null" ] || fail "no claim id"
wait_status "/v1/claims/$CLAIM" settled
get "/v1/claims/$CLAIM" "$ANN" >/dev/null
[ "$(J .approvedCents)" = "10500" ] || fail "approved $(J .approvedCents)"
[ "$(J .patientCents)" = "1500" ] || fail "patient share $(J .patientCents)"
[ "$(J .claimRef)" != "" ] || fail "empty claim reference"
[ "$(J .receiptKey)" = "claims/$CLAIM.csv" ] || fail "receipt key $(J .receiptKey)"
[ "$(curl -sS "http://127.0.0.1:$MOCK_PORT/stats" | jq -r .claims)" = "1" ] || fail "the insurer did not receive one claim"
[ "$(mail_count 'Claim settled')" = "1" ] || fail "receipt mail count is $(mail_count 'Claim settled')"
echo "claim: 10500 approved, 1500 patient, $(J .claimRef)"

say "Go approves a safe prescription and rejects an allergy"
STATUS=$(post "/v1/appointments/$APPT/prescriptions" "$ANN" '{"drug":"amoxicillin","dose":"500mg 3x daily","refills":1}')
[ "$STATUS" = "201" ] || fail "prescribe(amoxicillin) answered $STATUS: $(cat "$BODY")"
RX1="$(J .id)"
wait_status "/v1/prescriptions/$RX1" approved
STATUS=$(post "/v1/appointments/$APPT/prescriptions" "$ANN" '{"drug":"penicillin","dose":"250mg","refills":0}')
[ "$STATUS" = "201" ] || fail "prescribe(penicillin) answered $STATUS: $(cat "$BODY")"
RX2="$(J .id)"
wait_status "/v1/prescriptions/$RX2" rejected
get "/v1/prescriptions/$RX2" "$ANN" >/dev/null
[ "$(J .note)" = "allergy: penicillin" ] || fail "rejection note $(J .note)"
[ "$(mail_count 'Prescription approved')" = "1" ] || fail "approved Rx mail count is $(mail_count 'Prescription approved')"
[ "$(mail_count 'Prescription rejected')" = "1" ] || fail "rejected Rx mail count is $(mail_count 'Prescription rejected')"
echo "prescriptions: amoxicillin approved, penicillin rejected"

say "totals"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .patients)" = "2" ] || fail "patients $(J .patients)"
[ "$(J .appointments)" = "2" ] || fail "appointments $(J .appointments)"
[ "$(J .covered)" = "0" ] || fail "covered $(J .covered)"
[ "$(J .settled)" = "1" ] || fail "settled $(J .settled)"
[ "$(J .claims)" = "1" ] || fail "claims $(J .claims)"
[ "$(J .approvedCents)" = "10500" ] || fail "approved total $(J .approvedCents)"
[ "$(curl -sS "http://127.0.0.1:$MOCK_PORT/stats" | jq -r .rooms)" = "1" ] || fail "the video vendor was not called once"
echo "2 patients, 2 appointments, 1 settled, 1 claim, 10500 approved"

say "PASS: 3 runtimes, 6 systems, 5 consumers, insurer + video vendor, Go allergy guard, Python claim"
