#!/usr/bin/env bash
# 093-insurance-claims: FNOL with photos in S3, Go fraud guard, Python reserve
# and installment CSV, Node finalisation with external assessor + payment mock,
# email and ClickHouse loss metric. A high-risk claim stops in investigation.
# Seven systems: PostgreSQL, Redis (queue), MinIO/S3, Keycloak, Mailpit,
# ClickHouse and the assessor/payment mock (its own compose container).
set -euo pipefail
cd "$(dirname "$0")"

PORT=8090
GUARD_PORT=8091
RESERVER_PORT=8092
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-093-body.json
LOG=/tmp/arcod-093.log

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
wait_state() {
  local id="$1" who="$2" wanted="$3" state=""
  for _ in $(seq 1 180); do
    get "/v1/claims/$id" "$who" >/dev/null 2>&1 || true
    state="$(J .state 2>/dev/null || true)"
    [ "$state" = "$wanted" ] && return 0
    sleep 1
  done
  cat "$BODY" >&2 || true
  fail "claim $id never became $wanted"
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

say "run (Api 8090, Guard 8091, Reserver 8092, mock 9096)"
arcod_run run --impl --port "$PORT" . >"$LOG" 2>&1 &
wait_health "http://localhost:$PORT/v1/ping" "api"
wait_health "http://localhost:$GUARD_PORT/v1/ping" "guard (go)"
wait_health "http://localhost:$RESERVER_PORT/v1/ping" "reserver (python)"
wait_health "http://localhost:9096/healthz" "services mock"

ADJ="$(token adj1)"
H1="$(token holder1)"
H2="$(token holder2)"
AUD="$(token aud1)"
[ -n "$ADJ" ] && [ -n "$H1" ] && [ -n "$H2" ] && [ -n "$AUD" ] || fail "keycloak tokens"

say "auth boundaries and policy"
[ "$(get_anon /v1/board)" = "401" ] || fail "anonymous board must be 401"
[ "$(post /v1/policies "$H1" '{"policyNo":"P-1001","holderEmail":"holder1@claims.test","product":"home","coverageLimitCents":500000,"deductibleCents":25000,"premiumCents":24000}')" = "403" ] || fail "policyholder must not create a policy"
code="$(post /v1/policies "$ADJ" '{"policyNo":"P-1001","holderEmail":"holder1@claims.test","product":"home","coverageLimitCents":500000,"deductibleCents":25000,"premiumCents":24000}')"
[ "$code" = "201" ] || fail "create policy: $code"
POLICY="$(J .id)"
[ "$(post /v1/policies "$ADJ" '{"policyNo":"P-1001","holderEmail":"holder1@claims.test","product":"home","coverageLimitCents":500000,"deductibleCents":25000,"premiumCents":24000}')" = "409" ] || fail "duplicate policyNo must be 409"
[ "$(get "/v1/policies/$POLICY" "$H1")" = "200" ] || fail "holder1 reads own policy"
[ "$(get "/v1/policies/$POLICY" "$H2")" = "403" ] || fail "holder2 must not read another policy"

say "low-risk FNOL: draft, photo in S3, submit"
code="$(post "/v1/policies/$POLICY/claims" "$H1" '{"incidentDate":"2026-12-01","incidentType":"water","description":"Kitchen pipe burst","amountCents":120000}')"
[ "$code" = "201" ] || fail "create low-risk claim: $code"
CLAIM="$(J .id)"
[ "$(J .state)" = "draft" ] || fail "claim must be draft"
[ "$(post "/v1/policies/$POLICY/claims" "$H2" '{"incidentDate":"2026-12-01","incidentType":"water","description":"Not mine","amountCents":1000}')" = "403" ] || fail "holder2 must not file on holder1 policy"
[ "$(post "/v1/policies/$POLICY/claims" "$H1" '{"incidentDate":"2026-12-01","incidentType":"water","description":"Zero","amountCents":0}')" = "400" ] || fail "zero amount must be 400"
[ "$(post "/v1/claims/$CLAIM/submit" "$H1" '{}')" = "400" ] || fail "submit without evidence must be 400"
PHOTO="$(printf 'PNGDATA-photo-caption-1234567890' | base64)"
EVIDENCE="$(jq -n --arg c "$PHOTO" '{filename:"pipe.png",contentType:"image/png",content:$c}')"
[ "$(post "/v1/claims/$CLAIM/evidence" "$H2" "$EVIDENCE")" = "403" ] || fail "holder2 must not upload to holder1 claim"
code="$(post "/v1/claims/$CLAIM/evidence" "$H1" "$EVIDENCE")"
[ "$code" = "200" ] || fail "upload evidence: $code"
[ "$(J .bytes)" -gt 8 ] || fail "evidence bytes"
[ "$(J .evidenceCount)" = "1" ] || fail "evidence count"
[ "$(post "/v1/claims/$CLAIM/submit" "$H1" '{}')" = "200" ] || fail "submit claim"
[ "$(J .state)" = "screening" ] || fail "claim must be screening after submit"

say "Guard -> Reserver -> Node finalize: paid"
wait_state "$CLAIM" "$ADJ" "paid"
[ "$(get "/v1/claims/$CLAIM" "$ADJ")" = "200" ] || fail "claim read"
[ "$(J .riskLevel)" = "low" ] || fail "low risk level"
[ "$(J .reserveCents)" = "95000" ] || fail "reserve 120000-25000 = 95000"
[ "$(J .payableCents)" = "95000" ] || fail "payable 95000"
[ "$(J .installments)" = "2" ] || fail "two installments"
[ "$(J .paidCents)" = "95000" ] || fail "paid 95000"
case "$(J .assessmentRef)" in ASM-*) ;; *) fail "assessment ref" ;; esac
case "$(J .paymentRef)" in PAY-*) ;; *) fail "payment ref" ;; esac

say "installment schedule CSV from Python via S3"
[ "$(get "/v1/claims/$CLAIM/schedule.csv" "$AUD")" = "200" ] || fail "schedule csv"
grep -q 'claimId,policyNo,installment,dueDate,amountCents' "$BODY" || fail "schedule header"
grep -q "$CLAIM,P-1001,1," "$BODY" || fail "schedule installment 1"
grep -q ",47500" "$BODY" || fail "schedule split 47500"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/v1/claims/$CLAIM/schedule.csv" -H "authorization: Bearer $H1")" = "403" ] || fail "policyholder must not read schedule"

say "external assessor, payments and mail"
curl -s http://localhost:9096/v1/log -o "$BODY"
[ "$(jq '[.calls[] | select(.kind=="assess")] | length' "$BODY")" = "1" ] || fail "one assessor call"
[ "$(jq '[.calls[] | select(.kind=="pay")] | length' "$BODY")" = "2" ] || fail "two payment calls"
[ "$(mail_count 'Claim P-1001 paid')" = "1" ] || fail "paid email"

say "high-risk FNOL stops in investigation"
code="$(post "/v1/policies/$POLICY/claims" "$H1" '{"incidentDate":"2026-12-01","incidentType":"fire","description":"Warehouse fire","amountCents":400000}')"
[ "$code" = "201" ] || fail "create high-risk claim: $code"
HIGH="$(J .id)"
[ "$(post "/v1/claims/$HIGH/evidence" "$H1" "$EVIDENCE")" = "200" ] || fail "high-risk evidence"
[ "$(post "/v1/claims/$HIGH/submit" "$H1" '{}')" = "200" ] || fail "submit high-risk"
wait_state "$HIGH" "$ADJ" "investigation"
[ "$(get "/v1/claims/$HIGH" "$ADJ")" = "200" ] || fail "high claim read"
[ "$(J .riskLevel)" = "high" ] || fail "high risk level"
[ "$(J .payableCents)" = "0" ] || fail "high risk payable 0"
[ "$(J .paidCents)" = "0" ] || fail "high risk paid 0"
[ "$(mail_count 'Claim P-1001 under review')" = "1" ] || fail "review email"
curl -s http://localhost:9096/v1/log -o "$BODY"
[ "$(jq '[.calls[] | select(.kind=="pay")] | length' "$BODY")" = "2" ] || fail "no payment for high risk"

say "board"
[ "$(get /v1/board "$ADJ")" = "200" ] || fail "board"
[ "$(J .policies)" = "1" ] || fail "board policies"
[ "$(J .claims)" = "2" ] || fail "board claims"
[ "$(J .payments)" = "2" ] || fail "board payments"
[ "$(J .paidClaims)" = "1" ] || fail "board paidClaims"
[ "$(J .totalReserveCents)" = "470000" ] || fail "board totalReserveCents"
[ "$(J .totalPaidCents)" = "95000" ] || fail "board totalPaidCents"
[ "$(J .metrics)" = "2" ] || fail "board metrics"

say "PASS"
