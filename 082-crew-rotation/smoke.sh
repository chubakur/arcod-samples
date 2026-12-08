#!/usr/bin/env bash
# 082-crew-rotation: an airline crew desk where Node opens the door, Go checks
# duty limits against the roster, Python scores fatigue from the S3 pairings
# and Node publishes or blocks the roster.
# Six systems: Postgres, Redis (queue + kv), MinIO/S3, Keycloak, Mailpit and
# the crew desk mock. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8096
AUDITOR_PORT=8097
SCORER_PORT=8098
MOCK_PORT=9099
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-082-body.json
LOG=/tmp/arcod-082.log
MOCKLOG=/tmp/arcod-082-mock.log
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
  local id="$1" want="$2" status=""
  for _ in $(seq 1 120); do
    get "/v1/rotations/$id" "$ANN" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    sleep 1
  done
  fail "rotation $id stayed $status, wanted $want"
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

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
printf "%s\n" "$CHECK_OUT" | tail -1

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "crew desk mock"
node mocks/crew.mjs "$MOCK_PORT" >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 30); do
  curl -fsS "http://127.0.0.1:$MOCK_PORT/health" >/dev/null 2>&1 && break
  sleep 1
done

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "http://localhost:$AUDITOR_PORT/v1/ping" "go auditor"
wait_health "http://localhost:$SCORER_PORT/v1/ping" "python scorer"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + mock"

ANN="$(token ann)"
[ -n "$ANN" ] || fail "no token for ann"

say "anonymous create is 401"
STATUS=$(post /v1/rotations none '{"code":"ROT-900","base":"SVO","day":"2026-12-09","fleet":"A320","minCrew":2}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS"

say "register three crew members"
register() {
  local code="$1" name="$2" role="$3" base="$4" email="$5"
  STATUS=$(post /v1/crew "$ANN" "{\"code\":\"$code\",\"name\":\"$name\",\"role\":\"$role\",\"base\":\"$base\",\"contact\":\"$email\"}")
  [ "$STATUS" = "201" ] || fail "registerCrew($code) answered $STATUS: $(cat "$BODY")"
  jq -r .id "$BODY"
}
ANN_ID=$(register C-101 "Anna Petrova" captain SVO ann@crew.test)
BEN_ID=$(register C-102 "Boris Ivanov" firstOfficer SVO ben@crew.test)
CY_ID=$(register C-103 "Cyril Orlov" cabin LED cy@crew.test)
echo "crew: $ANN_ID $BEN_ID $CY_ID"

STATUS=$(post /v1/crew "$ANN" '{"code":"C-101","name":"Duplicate","role":"captain","base":"SVO","contact":"dup@crew.test"}')
[ "$STATUS" = "409" ] || fail "duplicate crew answered $STATUS, expected 409"

qual() {
  local crew="$1" kind="$2" rating="$3" until="$4"
  STATUS=$(post "/v1/crew/$crew/qualifications" "$ANN" "{\"kind\":\"$kind\",\"rating\":\"$rating\",\"validUntil\":\"$until\",\"issuer\":\"CAA\"}")
  [ "$STATUS" = "201" ] || fail "addQualification($kind) answered $STATUS: $(cat "$BODY")"
}
qual "$ANN_ID" typeRating A320 2027-06-01
qual "$ANN_ID" medical MED1 2027-03-01
qual "$BEN_ID" typeRating A320 2027-06-01
qual "$BEN_ID" medical MED1 2026-12-01
qual "$CY_ID" cabin CAB 2027-01-01
qual "$CY_ID" medical MED1 2027-01-01
echo "qualifications: ann ok, ben medical expired on 2026-12-01"

make_rotation() {
  local code="$1" base="$2" day="$3"
  STATUS=$(post /v1/rotations "$ANN" "{\"code\":\"$code\",\"base\":\"$base\",\"day\":\"$day\",\"fleet\":\"A320\",\"minCrew\":2}")
  [ "$STATUS" = "201" ] || fail "createRotation($code) answered $STATUS: $(cat "$BODY")"
  ROT=$(J .id)
  [ -n "$ROT" ] && [ "$ROT" != "null" ] || fail "no rotation id"
}
assign() {
  local rot="$1" code="$2" role="$3"
  STATUS=$(post "/v1/rotations/$rot/assignments" "$ANN" "{\"crewCode\":\"$code\",\"role\":\"$role\"}")
  [ "$STATUS" = "201" ] || fail "assignCrew($code) answered $STATUS: $(cat "$BODY")"
}
publish() {
  STATUS=$(post "/v1/rotations/$1/publish" "$ANN" '{"note":"night pairings"}')
  [ "$STATUS" = "202" ] || fail "publishRotation answered $STATUS: $(cat "$BODY")"
}

say "SVO rotation: 3 legs from the crew desk, 990 min of duty"
make_rotation ROT-101 SVO 2026-12-09
SVOROT="$ROT"
get "/v1/rotations/$SVOROT" "$ANN" >/dev/null
[ "$(J .legs)" = "3" ] || fail "legs $(J .legs)"
[ "$(J .blockMinutes)" = "260" ] || fail "block $(J .blockMinutes)"
[ "$(J .dutyMinutes)" = "990" ] || fail "duty $(J .dutyMinutes)"
[ "$(J .externalRef)" = "PAIR-SVO-3" ] || fail "pairing $(J .externalRef)"
assign "$SVOROT" C-101 captain
assign "$SVOROT" C-102 firstOfficer
STATUS=$(post "/v1/rotations/$SVOROT/assignments" "$ANN" '{"crewCode":"C-101","role":"captain"}')
[ "$STATUS" = "409" ] || fail "double assignment answered $STATUS, expected 409"
publish "$SVOROT"
wait_status "$SVOROT" blocked
get "/v1/rotations/$SVOROT" "$ANN" >/dev/null
[ "$(J .violations)" = "2" ] || fail "violations $(J .violations)"
[ "$(J .fatigueScore)" = "100" ] || fail "fatigue $(J .fatigueScore)"
[ "$(J .note)" = "legality: 2 violation(s)" ] || fail "note $(J .note)"
get "/v1/rotations/$SVOROT/violations" "$ANN" >/dev/null
[ "$(jq '[.[] | select(.code == "qualification_expired" and .crewCode == "C-102")] | length' "$BODY")" = "1" ] || fail "ben's expired medical was not found"
[ "$(jq '[.[] | select(.code == "duty_exceeded")] | length' "$BODY")" = "1" ] || fail "duty violation missing"
echo "blocked: 2 violations, fatigue 100, crew desk not called"

say "the fatigue CSV is a file from S3"
STATUS=$(curl -sS -o /tmp/arcod-082-fatigue.csv -D /tmp/arcod-082-fatigue.head -w "%{http_code}" "$BASE/v1/rotations/$SVOROT/report" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "report answered $STATUS"
grep -qi 'content-type: text/csv' /tmp/arcod-082-fatigue.head || fail "report is not text/csv"
head -1 /tmp/arcod-082-fatigue.csv | grep -q '^crewCode,name,role,dutyMinutes,blockMinutes,nightLegs,fatigueScore' || fail "report header is not csv"
grep -q 'C-102,Boris Ivanov,firstOfficer,990,260,1,100' /tmp/arcod-082-fatigue.csv || fail "ben's row is wrong"
grep -q 'SUMMARY,,,990,260,1,100' /tmp/arcod-082-fatigue.csv || fail "summary row is wrong"
echo "fatigue: $(wc -l < /tmp/arcod-082-fatigue.csv | tr -d ' ') lines, night legs 1"

say "LED rotation: 2 legs, 320 min of duty, a clean roster is published"
make_rotation ROT-102 LED 2026-12-10
LEDROT="$ROT"
get "/v1/rotations/$LEDROT" "$ANN" >/dev/null
[ "$(J .legs)" = "2" ] || fail "led legs $(J .legs)"
[ "$(J .dutyMinutes)" = "320" ] || fail "led duty $(J .dutyMinutes)"
assign "$LEDROT" C-101 captain
assign "$LEDROT" C-103 cabin
publish "$LEDROT"
wait_status "$LEDROT" published
get "/v1/rotations/$LEDROT" "$ANN" >/dev/null
[ "$(J .violations)" = "0" ] || fail "led violations $(J .violations)"
[ "$(J .fatigueScore)" = "42" ] || fail "led fatigue $(J .fatigueScore)"
[ "$(J .externalRef)" = "ACK-1" ] || fail "led ack $(J .externalRef)"
grep -q 'request.*roster' "$MOCKLOG" || fail "the crew desk never saw the roster"
echo "published: ack ACK-1, fatigue 42"

say "a published rotation cannot be published again"
STATUS=$(post "/v1/rotations/$LEDROT/publish" "$ANN" '{"note":"again"}')
[ "$STATUS" = "409" ] || fail "republish answered $STATUS, expected 409"

say "mail and totals"
[ "$(mail_count 'blocked')" = "3" ] || fail "blocked mail count is $(mail_count 'blocked')"
[ "$(mail_count 'published')" = "2" ] || fail "published mail count is $(mail_count 'published')"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .crew)" = "3" ] || fail "crew $(J .crew)"
[ "$(J .rotations)" = "2" ] || fail "rotations $(J .rotations)"
[ "$(J .published)" = "1" ] || fail "published $(J .published)"
[ "$(J .blocked)" = "1" ] || fail "blocked $(J .blocked)"
[ "$(J .violations)" = "2" ] || fail "violations total $(J .violations)"
[ "$(J .blockMinutes)" = "440" ] || fail "block total $(J .blockMinutes)"
echo "3 crew, 2 rotations, 1 published, 1 blocked, 2 violations, 440 block minutes"

say "PASS: 3 runtimes, 6 systems, 3 consumers, Go legality, Python fatigue, crew desk ack"
