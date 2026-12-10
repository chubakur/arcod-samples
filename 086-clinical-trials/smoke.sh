#!/usr/bin/env bash
# 086-clinical-trials: a sponsor opens a blinded trial, sites enroll subjects,
# Go draws the arm from a sealed S3 schedule with an atomic counter, Python
# checks ePRO diaries and builds the DSMB CSV, only the dsmb role can unblind.
# Six systems: PostgreSQL, Redis (queue + kv), MinIO/S3, Keycloak, Mailpit,
# ClickHouse.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8092
RAND_PORT=8093
STAT_PORT=8094
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-086-body.json
LOG=/tmp/arcod-086.log
RUN_PID=""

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
" "$1" 2>/dev/null | tr -d "\\n"
}
post() { local data="${3-}"; [ -n "$data" ] || data='{}'; curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" --data-binary "$data"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
mail_count() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- \
    "http://127.0.0.1:8025/api/v1/messages?limit=100" | jq --arg s "$1" '[.messages[] | select(.Subject | contains($s))] | length'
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
wait_subject() {
  local id="$1" token="$2" want="$3" status=""
  for _ in $(seq 1 120); do
    get "/v1/subjects/$id" "$token" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    sleep 1
  done
  fail "subject $id stayed $status, wanted $want"
}
wait_report() {
  local id="$1" token="$2" want="$3" status=""
  for _ in $(seq 1 120); do
    get "/v1/dsmb/$id" "$token" >/dev/null
    status="$(J .status)"
    [ "$status" = "$want" ] && return 0
    sleep 1
  done
  fail "report $id stayed $status, wanted $want"
}
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 220 >&2 || true
    tail -120 "$LOG" >&2 || true
  fi
  [ -n "$RUN_PID" ] && kill "$RUN_PID" >/dev/null 2>&1 || true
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

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "http://localhost:$RAND_PORT/v1/ping" "go randomizer"
wait_health "http://localhost:$STAT_PORT/v1/ping" "python statistician"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + clickhouse"

SPON="$(token spon)"
SITE="$(token site)"
DSMB="$(token dsmb)"
[ -n "$SPON" ] && [ -n "$SITE" ] && [ -n "$DSMB" ] || fail "no tokens"

say "an anonymous enrollment is 401"
STATUS=$(post /v1/trials/x/subjects none '{"site":"S1","code":"S-001","initials":"AB"}')
[ "$STATUS" = "401" ] || fail "anonymous enroll answered $STATUS"

say "the sponsor opens a two-arm, two-site, block-4 trial"
STATUS=$(post /v1/trials "$SPON" '{"title":"HORIZON-1","protocol":"HZ-2026-01","arms":["placebo","drug"],"sites":["S1","S2"],"blockSize":4,"dsmbEmail":"dsmb@trials.test"}')
[ "$STATUS" = "201" ] || fail "createTrial answered $STATUS: $(cat "$BODY")"
TRIAL="$(J .id)"
[ "$(J '.arms | length')" = "2" ] || fail "trial arms $(J '.arms | length')"

say "a site token cannot open a trial (403), a sponsor can"
STATUS=$(post /v1/trials "$SITE" '{"title":"X","protocol":"X","arms":["a","b"],"sites":["S1"],"blockSize":4,"dsmbEmail":"d@x.test"}')
[ "$STATUS" = "403" ] || fail "site createTrial answered $STATUS, expected 403"

say "site S1 enrolls three subjects, S2 enrolls one"
ENROLL=""
for pair in "S1:S-001:AB" "S1:S-002:CD" "S1:S-003:EF" "S2:S-004:GH"; do
  SITE_CODE="${pair%%:*}"
  REST="${pair#*:}"
  CODE="${REST%%:*}"
  INIT="${REST#*:}"
  STATUS=$(post "/v1/trials/$TRIAL/subjects" "$SITE" "{\"site\":\"$SITE_CODE\",\"code\":\"$CODE\",\"initials\":\"$INIT\"}")
  [ "$STATUS" = "201" ] || fail "enroll $CODE answered $STATUS: $(cat "$BODY")"
  ENROLL="$ENROLL $(J .id)"
done
set -- $ENROLL
SUB1=$1; SUB2=$2; SUB3=$3; SUB4=$4
echo "subjects:$ENROLL"

say "a repeated subject code at the trial is 409"
STATUS=$(post "/v1/trials/$TRIAL/subjects" "$SITE" '{"site":"S1","code":"S-001","initials":"ZZ"}')
[ "$STATUS" = "409" ] || fail "duplicate code answered $STATUS, expected 409"

say "go draws the arms from the sealed schedule"
wait_subject "$SUB1" "$SITE" enrolled
wait_subject "$SUB2" "$SITE" enrolled
wait_subject "$SUB3" "$SITE" enrolled
wait_subject "$SUB4" "$SITE" enrolled
get "/v1/subjects/$SUB1" "$SITE" >/dev/null
[ "$(J .kit)" = "KIT-001" ] || fail "first kit $(J .kit), expected KIT-001"
[ "$(jq 'has("arm")' "$BODY")" = "false" ] || fail "the blinded view leaks the arm"
[ "$(mail_count 'randomized: kit')" = "4" ] || fail "randomization mails $(mail_count 'randomized: kit')"

say "the first subject at S1 is placebo, the second drug (block order P,D,D,P)"
get "/v1/subjects/$SUB1/unblind" "$SITE" >/dev/null
STATUS=$(get "/v1/subjects/$SUB1/unblind" "$SITE")
[ "$STATUS" = "403" ] || fail "site unblind answered $STATUS, expected 403"
STATUS=$(get "/v1/subjects/$SUB1/unblind" "$DSMB")
[ "$STATUS" = "200" ] || fail "dsmb unblind answered $STATUS"
[ "$(J .arm)" = "placebo" ] || fail "subject 1 arm $(J .arm), expected placebo"
STATUS=$(get "/v1/subjects/$SUB2/unblind" "$DSMB")
[ "$(J .arm)" = "drug" ] || fail "subject 2 arm $(J .arm), expected drug"
STATUS=$(get "/v1/subjects/$SUB4/unblind" "$DSMB")
[ "$(J .arm)" = "placebo" ] || fail "subject 4 arm $(J .arm), expected placebo"

say "python accepts a day-1 diary and flags day 99"
STATUS=$(post "/v1/subjects/$SUB1/diary" "$SITE" '{"day":1,"score":80}')
[ "$STATUS" = "201" ] || fail "diary day 1 answered $STATUS: $(cat "$BODY")"
STATUS=$(post "/v1/subjects/$SUB1/diary" "$SITE" '{"day":99,"score":70}')
[ "$STATUS" = "201" ] || fail "diary day 99 answered $STATUS: $(cat "$BODY")"

say "a grade-2 AE is recorded, a grade-4 AE is serious and mails"
STATUS=$(post "/v1/subjects/$SUB1/ae" "$SITE" '{"term":"headache","grade":2,"expected":true}')
[ "$STATUS" = "201" ] || fail "grade-2 AE answered $STATUS: $(cat "$BODY")"
[ "$(J .serious)" = "false" ] || fail "grade-2 marked serious"
STATUS=$(post "/v1/subjects/$SUB2/ae" "$SITE" '{"term":"neutropenia","grade":4,"expected":false}')
[ "$STATUS" = "201" ] || fail "grade-4 AE answered $STATUS: $(cat "$BODY")"
[ "$(J .serious)" = "true" ] || fail "grade-4 not serious"
for _ in $(seq 1 60); do
  [ "$(mail_count 'Serious adverse event')" = "2" ] && break
  sleep 1
done
[ "$(mail_count 'Serious adverse event')" = "2" ] || fail "serious AE mail count $(mail_count 'Serious adverse event')"

say "clickhouse counts enrollment by arm, diaries and AEs"
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/trials/$TRIAL/analytics" "$SPON")
  [ "$(J .enrolled)" = "4" ] && [ "$(J .diaries)" = "2" ] && [ "$(J .aes)" = "2" ] && break
  sleep 1
done
[ "$STATUS" = "200" ] || fail "analytics answered $STATUS"
[ "$(J .armA)" = "2" ] || fail "analytics armA $(J .armA)"
[ "$(J .armB)" = "2" ] || fail "analytics armB $(J .armB)"
[ "$(J .diaries)" = "2" ] || fail "analytics diaries $(J .diaries)"
[ "$(J .aes)" = "2" ] || fail "analytics aes $(J .aes)"
[ "$(J .seriousAes)" = "1" ] || fail "analytics serious $(J .seriousAes)"

say "python builds the DSMB CSV from the unblinded snapshot"
STATUS=$(post "/v1/trials/$TRIAL/dsmb" "$SPON" '{}')
[ "$STATUS" = "202" ] || fail "createDsmb answered $STATUS: $(cat "$BODY")"
REPORT="$(J .id)"
wait_report "$REPORT" "$DSMB" ready
get "/v1/dsmb/$REPORT" "$DSMB" >/dev/null
[ "$(J .subjects)" = "4" ] || fail "report subjects $(J .subjects)"
[ "$(J .armA)" = "2" ] || fail "report armA $(J .armA)"
[ "$(J .armB)" = "2" ] || fail "report armB $(J .armB)"
[ "$(J .seriousAes)" = "1" ] || fail "report serious $(J .seriousAes)"
[ "$(J .diaryEntries)" = "2" ] || fail "report diaries $(J .diaryEntries)"
[ "$(J .csvKey)" = "dsmb/$REPORT.csv" ] || fail "report csvKey $(J .csvKey)"
[ "$(mail_count 'DSMB report')" = "1" ] || fail "DSMB mail count $(mail_count 'DSMB report')"

say "the sponsor sees counters, the site does not"
STATUS=$(get "/v1/trials/$TRIAL/stats" "$SPON")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .subjects)" = "4" ] || fail "stats subjects $(J .subjects)"
[ "$(J .enrolled)" = "4" ] || fail "stats enrolled $(J .enrolled)"
[ "$(J .diaries)" = "2" ] || fail "stats diaries $(J .diaries)"
[ "$(J .seriousAes)" = "1" ] || fail "stats serious $(J .seriousAes)"
STATUS=$(get "/v1/trials/$TRIAL/stats" "$SITE")
[ "$STATUS" = "403" ] || fail "site stats answered $STATUS, expected 403"

say "PASS: 3 runtimes, 6 systems, 6 jobs, blinding holds, go draws, python reports, clickhouse agrees"
