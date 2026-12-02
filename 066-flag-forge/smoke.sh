#!/usr/bin/env bash
# 066-flag-forge: Node control plane (Postgres, Redis, S3, ClickHouse, Keycloak,
# Mailpit), Go edge (Redis snapshot + exposure queue) and Python tally (Redis
# aggregates). The smoke publishes a flag, evaluates it on the Go edge, starts
# an experiment, sends exposures and conversions through the Python consumer,
# reads the raw rows back from ClickHouse and concludes with a CSV in S3.
# Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
GO_PORT="${GO_PORT:-8097}"
PY_PORT="${PY_PORT:-8098}"
BASE="http://localhost:$PORT"
GO_BASE="http://localhost:$GO_PORT"
PY_BASE="http://localhost:$PY_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-066-body.json
SUBJECTS=/tmp/arcod-066-subjects.txt

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 300 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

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
post_public() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -d "$2"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
get_go() { curl -sS -o "$BODY" -w "%{http_code}" "$GO_BASE$1"; }
get_py() { curl -sS -o "$BODY" -w "%{http_code}" "$PY_BASE$1"; }
mail_count() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true; }

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
arcod_run check | tail -2

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo "built"

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
for _ in $(seq 1 180); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" || true)" = "200" ] && break
  sleep 1
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz")" = "200" ] || fail "node service is not healthy"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$GO_BASE/healthz")" = "200" ] || fail "go service is not healthy"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$PY_BASE/healthz")" = "200" ] || fail "python service is not healthy"
echo "health: node + go + python + postgres + redis + s3 + clickhouse + keycloak + mailpit"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "flag"
C=$(post_public /v1/flags '{"key":"checkout_v2","name":"Checkout v2","ownerEmail":"ann@example.com"}')
[ "$C" = "401" ] || fail "anonymous createFlag answered $C"
C=$(post /v1/flags "$ANN" '{"key":"BAD KEY","name":"Broken","ownerEmail":"ann@example.com"}')
[ "$C" = "400" ] || fail "invalid key answered $C"
C=$(post /v1/flags "$ANN" '{"key":"checkout_v2","name":"Checkout v2","ownerEmail":"ann@example.com"}')
[ "$C" = "201" ] || fail "createFlag answered $C: $(cat "$BODY")"
FLAG_ID=$(J .flag.id)
[ "$(J '.variants | length')" = "2" ] || fail "a new flag has $(J '.variants | length') variants"
C=$(post /v1/flags "$ANN" '{"key":"checkout_v2","name":"Again","ownerEmail":"ann@example.com"}')
[ "$C" = "409" ] || fail "duplicate key answered $C"
say "flag: $FLAG_ID, two variants, 401 / 400 / 409"

say "rules"
C=$(post "/v1/flags/$FLAG_ID/rules" "$BEN" '{"priority":1,"attribute":"plan","value":"enterprise","variantName":"treatment"}')
[ "$C" = "403" ] || fail "another user added a rule: $C"
C=$(post "/v1/flags/$FLAG_ID/rules" "$ANN" '{"priority":1,"attribute":"plan","value":"enterprise","variantName":"nope"}')
[ "$C" = "400" ] || fail "rule to an unknown variant answered $C"
C=$(post "/v1/flags/$FLAG_ID/rules" "$ANN" '{"priority":1,"attribute":"plan","value":"enterprise","variantName":"treatment"}')
[ "$C" = "201" ] || fail "addRule answered $C: $(cat "$BODY")"
say "rules: enterprise -> treatment, unknown variant 400, other user 403"

say "publish"
C=$(post "/v1/flags/$FLAG_ID/publish" "$BEN" '{}')
[ "$C" = "403" ] || fail "another user published: $C"
C=$(post "/v1/flags/$FLAG_ID/publish" "$ANN" '{}')
[ "$C" = "200" ] || fail "publish answered $C: $(cat "$BODY")"
[ "$(J .flag.version)" = "1" ] || fail "version is $(J .flag.version)"
[ "$(J .flag.state)" = "live" ] || fail "state is $(J .flag.state)"
say "publish: version 1, live, snapshot in Redis"

say "go edge"
C=$(get_go "/v1/evaluate?key=no_such_flag&subjectId=s1&plan=free")
[ "$C" = "404" ] || fail "unknown flag answered $C"
C=$(get_go "/v1/evaluate?key=checkout_v2&subjectId=ent-1&plan=enterprise")
[ "$C" = "200" ] || fail "rule evaluation answered $C: $(cat "$BODY")"
[ "$(J .variant)" = "treatment" ] || fail "enterprise got $(J .variant)"
[ "$(J .reason)" = "rule" ] || fail "enterprise reason is $(J .reason)"
C=$(get_go "/v1/evaluate?key=checkout_v2&subjectId=ent-1&plan=enterprise")
[ "$(J .variant)" = "treatment" ] || fail "the same subject changed variant"
FIRST=$(J .variant)
C=$(get_go "/v1/evaluate?key=checkout_v2&subjectId=stable-1&plan=free")
[ "$C" = "200" ] || fail "stable evaluation answered $C"
STABLE=$(J .variant)
C=$(get_go "/v1/evaluate?key=checkout_v2&subjectId=stable-1&plan=free")
[ "$(J .variant)" = "$STABLE" ] || fail "the same subject changed variant ($STABLE -> $(J .variant))"
say "edge: rule match treatment, stable bucket $STABLE"

say "rollout split"
: > "$SUBJECTS"
for i in $(seq 1 30); do
  C=$(get_go "/v1/evaluate?key=checkout_v2&subjectId=free-$i&plan=free")
  [ "$C" = "200" ] || fail "evaluate free-$i answered $C"
  echo "$(J .variant) free-$i" >> "$SUBJECTS"
done
CTRL_PRE=$(awk '$1=="control"' "$SUBJECTS" | wc -l | tr -d ' ')
TREAT_PRE=$(awk '$1=="treatment"' "$SUBJECTS" | wc -l | tr -d ' ')
[ "$CTRL_PRE" -gt 0 ] || fail "no control in 30 free evaluations"
[ "$TREAT_PRE" -gt 0 ] || fail "no treatment in 30 free evaluations"
say "split: control $CTRL_PRE / treatment $TREAT_PRE in 30"

say "experiment"
C=$(post "/v1/flags/$FLAG_ID/experiments" "$BEN" '{"name":"Checkout test","metric":"purchase","minExposures":30}')
[ "$C" = "403" ] || fail "another user started an experiment: $C"
C=$(post "/v1/flags/$FLAG_ID/experiments" "$ANN" '{"name":"Checkout test","metric":"purchase","minExposures":30}')
[ "$C" = "201" ] || fail "startExperiment answered $C: $(cat "$BODY")"
EXP=$(J .id)
C=$(post "/v1/flags/$FLAG_ID/experiments" "$ANN" '{"name":"Second","metric":"purchase","minExposures":30}')
[ "$C" = "409" ] || fail "a second running experiment answered $C"
say "experiment: $EXP, second 409"

say "exposures"
: > "$SUBJECTS"
for i in $(seq 1 40); do
  C=$(get_go "/v1/evaluate?key=checkout_v2&subjectId=exp-$i&plan=free")
  [ "$C" = "200" ] || fail "evaluate exp-$i answered $C"
  echo "$(J .variant) exp-$i" >> "$SUBJECTS"
done
TREAT=$(awk '$1=="treatment"{print $2}' "$SUBJECTS" | head -12)
CTRL=$(awk '$1=="control"{print $2}' "$SUBJECTS" | head -4)
TREAT_N=$(printf "%s" "$TREAT" | grep -c . || true)
CTRL_N=$(printf "%s" "$CTRL" | grep -c . || true)
[ "$TREAT_N" -ge 12 ] || fail "treatment has only $TREAT_N subjects"
[ "$CTRL_N" -ge 4 ] || fail "control has only $CTRL_N subjects"
say "exposures: $TREAT_N treatment / $CTRL_N control subjects picked for conversion"

say "conversions"
C=$(post_public /v1/experiments/not-a-real-experiment/conversions '{"subjectId":"x","variant":"treatment"}')
[ "$C" = "404" ] || fail "unknown experiment answered $C"
for s in $TREAT; do
  C=$(post_public "/v1/experiments/$EXP/conversions" "{\"subjectId\":\"$s\",\"variant\":\"treatment\"}")
  [ "$C" = "200" ] || fail "conversion $s answered $C: $(cat "$BODY")"
done
for s in $CTRL; do
  C=$(post_public "/v1/experiments/$EXP/conversions" "{\"subjectId\":\"$s\",\"variant\":\"control\"}")
  [ "$C" = "200" ] || fail "conversion $s answered $C: $(cat "$BODY")"
done
C=$(post_public "/v1/experiments/$EXP/conversions" "{\"subjectId\":\"exp-1\",\"variant\":\"nonexistent\"}")
[ "$C" = "409" ] || fail "unknown variant answered $C"
say "conversions: $TREAT_N treatment, $CTRL_N control, unknown variant 409"

say "python tally"
EXPECT_CONV=$((TREAT_N + CTRL_N))
TOTAL=0
CONV=0
for _ in $(seq 1 160); do
  C=$(get_py "/v1/summary/$EXP")
  [ "$C" = "200" ] || fail "summary answered $C"
  TOTAL=$(J .totalExposures)
  CONV=$(J .totalConversions)
  [ "$TOTAL" -ge 40 ] && [ "$CONV" -ge "$EXPECT_CONV" ] && break
  sleep 0.25
done
[ "$TOTAL" -ge 40 ] || fail "summary saw only $TOTAL exposures"
[ "$CONV" -ge "$EXPECT_CONV" ] || fail "summary saw $CONV conversions"
LEADER=$(J .leader)
[ "$LEADER" = "treatment" ] || fail "leader is '$LEADER'"
[ "$(J .significant)" = "true" ] || fail "result is not significant"
Z=$(J '.variants[] | select(.variant=="treatment") | .zscore')
say "tally: $TOTAL exposures, $CONV conversions, treatment z=$Z, leader treatment"

say "clickhouse archive"
EXPOSED=0
ARCHIVED_CONV=0
for _ in $(seq 1 200); do
  C=$(get "/v1/experiments/$EXP/telemetry" "$ANN")
  [ "$C" = "200" ] || fail "telemetry answered $C"
  EXPOSED=$(J .exposures)
  ARCHIVED_CONV=$(J .conversions)
  [ "$EXPOSED" -ge 40 ] && [ "$ARCHIVED_CONV" -ge "$EXPECT_CONV" ] && break
  sleep 0.25
done
[ "$EXPOSED" -ge 40 ] || fail "clickhouse holds $EXPOSED exposures"
[ "$ARCHIVED_CONV" -ge "$EXPECT_CONV" ] || fail "clickhouse holds $ARCHIVED_CONV conversions"
say "archive: $EXPOSED exposures, $ARCHIVED_CONV conversions in ClickHouse"

say "conclude"
C=$(post "/v1/experiments/$EXP/conclude" "$BEN" '{}')
[ "$C" = "403" ] || fail "another user concluded: $C"
C=$(post "/v1/experiments/$EXP/conclude" "$ANN" '{}')
[ "$C" = "200" ] || fail "conclude answered $C: $(cat "$BODY")"
STATE=""
for _ in $(seq 1 120); do
  C=$(get "/v1/experiments/$EXP" "$ANN")
  [ "$C" = "200" ] || fail "experiment poll answered $C"
  STATE=$(J .experiment.state)
  [ "$STATE" = "concluded" ] && break
  sleep 0.25
done
[ "$STATE" = "concluded" ] || fail "experiment stayed $STATE"
[ "$(J .experiment.winner)" = "treatment" ] || fail "winner is $(J .experiment.winner)"
C=$(post "/v1/experiments/$EXP/conclude" "$ANN" '{}')
[ "$C" = "409" ] || fail "second conclude answered $C"
say "conclude: concluded, winner treatment, second 409"

say "report"
curl -sS -D /tmp/arcod-066-headers -o /tmp/arcod-066-report.csv "$BASE/v1/experiments/$EXP/report" -H "authorization: Bearer $ANN"
grep -qi '^content-type: text/csv' /tmp/arcod-066-headers || fail "report is not text/csv"
grep -q '^variant,exposures,conversions,rate,zscore,control' /tmp/arcod-066-report.csv || fail "report has no header"
grep -q '^winner,treatment' /tmp/arcod-066-report.csv || fail "report has no winner"
grep -q '^significant,yes' /tmp/arcod-066-report.csv || fail "report is not significant"
C=$(get "/v1/experiments/$EXP/report" "$BEN"); [ "$C" = "403" ] || fail "another user downloaded the report: $C"
say "report: text/csv from S3, winner treatment, other user 403"

say "mail"
LETTERS=$(mail_count)
printf '%s' "$LETTERS" | grep -q "Experiment concluded: Checkout test" || fail "conclusion letter is missing"
say "mail: conclusion letter in Mailpit"

say "edge counter"
EVALS=$(docker compose -f "$COMPOSE" exec -T queue redis-cli GET eval:checkout_v2 2>/dev/null | tr -d '\r')
[ -n "$EVALS" ] && [ "$EVALS" -ge 40 ] || fail "edge counter is '$EVALS'"
say "counter: eval:checkout_v2 = $EVALS"

say "PASS"
echo "PASS: 066-flag-forge (node + go + python, 6 external systems)"
