#!/usr/bin/env bash
# 067-carbon-registry: Node API (Keycloak, S3, ClickHouse, Mailpit), Python
# ledger (the only Postgres writer: issuance, holdings, retirements) and the Go
# serial guard (S3 attestation + Redis range map + queue verdict).
# The smoke issues a batch, waits for the Go verdict, moves credits, retires a
# tranche, downloads the certificate and reads the archive from ClickHouse.
# Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8092}"
LEDGER_PORT="${LEDGER_PORT:-8093}"
GUARD_PORT="${GUARD_PORT:-8094}"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-067-body.json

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
mail_count() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true; }
wait_status() {
  for _ in $(seq 1 60); do
    get "/v1/batches/$1" "$2" >/dev/null || true
    S=$(J .batch.status 2>/dev/null || true)
    [ "$S" = "$3" ] && return 0
    sleep 0.5
  done
  return 1
}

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
for url in "$BASE/healthz" "http://localhost:$LEDGER_PORT/healthz" "http://localhost:$GUARD_PORT/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url is not healthy"
done
echo "health: node + python + go + postgres + redis + s3 + clickhouse + keycloak + mailpit"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "project"
C=$(post_public /v1/projects '{"name":"Kariba Forest","code":"KAR-01","country":"ZW","methodology":"VCS-001","ownerEmail":"ann@example.com"}')
[ "$C" = "401" ] || fail "anonymous createProject answered $C"
C=$(post /v1/projects "$ANN" '{"name":"Kariba Forest","code":"KAR-01","country":"ZW","methodology":"VCS-001","ownerEmail":"ann@example.com"}')
[ "$C" = "201" ] || fail "createProject answered $C: $(cat "$BODY")"
PROJ=$(J .id)
C=$(post /v1/projects "$ANN" '{"name":"Kariba Forest","code":"KAR-01","country":"ZW","methodology":"VCS-001","ownerEmail":"ann@example.com"}')
[ "$C" = "409" ] || fail "duplicate project code answered $C"
say "project: $PROJ, duplicate 409"

say "issue batch"
C=$(post "/v1/projects/$PROJ/batches" "$ANN" '{"vintage":2023,"quantity":0}')
[ "$C" = "400" ] || fail "zero quantity answered $C"
C=$(post "/v1/projects/$PROJ/batches" "$BEN" '{"vintage":2023,"quantity":500}')
[ "$C" = "403" ] || fail "another user issued a batch: $C"
C=$(post "/v1/projects/$PROJ/batches" "$ANN" '{"vintage":2023,"quantity":500}')
[ "$C" = "202" ] || fail "issueBatch answered $C: $(cat "$BODY")"
BATCH=$(J .id)
[ "$(J .status)" = "pending" ] || fail "a new batch is $(J .status)"
wait_status "$BATCH" "$ANN" active || fail "batch stayed $(J .batch.status): $(J .batch.reason)"
[ "$(J .batch.serialStart)" = "1" ] && [ "$(J .batch.serialEnd)" = "500" ] || fail "serials $(J .batch.serialStart)-$(J .batch.serialEnd)"
say "batch: $BATCH active, serials 1-500, verdict $(J .batch.verdict)"

say "attestation and range map"
docker compose -f "$COMPOSE" exec -T s3 wget -qO- "http://127.0.0.1:9000/files?list-type=2&prefix=objects/attestations/" 2>/dev/null | grep -q "$BATCH" || fail "no attestation object for $BATCH in S3"
RANGES=$(docker compose -f "$COMPOSE" exec -T queue redis-cli GET "msg:ranges:$PROJ" 2>/dev/null | tr -d "\r")
printf '%s' "$RANGES" | grep -q "$BATCH" || fail "the range map has no $BATCH"
say "range map holds $BATCH"

say "transfer"
C=$(post "/v1/batches/$BATCH/transfers" "$BEN" '{"toHolder":"ben","quantity":10,"note":"x"}')
[ "$C" = "403" ] || fail "another user moved credits: $C"
C=$(post "/v1/batches/$BATCH/transfers" "$ANN" '{"toHolder":"ann","quantity":10,"note":"self"}')
[ "$C" = "400" ] || fail "a self transfer answered $C"
C=$(post "/v1/batches/$BATCH/transfers" "$ANN" '{"toHolder":"ben","quantity":100,"note":"forward sale"}')
[ "$C" = "201" ] || fail "transfer answered $C: $(cat "$BODY")"
C=$(post "/v1/batches/$BATCH/transfers" "$ANN" '{"toHolder":"ben","quantity":450,"note":"too much"}')
[ "$C" = "409" ] || fail "an overdraw answered $C"
C=$(get "/v1/batches/$BATCH/holdings" "$ANN")
[ "$C" = "200" ] || fail "holdings answered $C"
[ "$(J .total)" = "500" ] || fail "holdings total $(J .total)"
ANN_Q=$(J '.items[] | select(.holder=="ann") | .quantity')
BEN_Q=$(J '.items[] | select(.holder=="ben") | .quantity')
[ "$ANN_Q" = "400" ] && [ "$BEN_Q" = "100" ] || fail "holdings ann=$ANN_Q ben=$BEN_Q"
say "transfer: ann 400 / ben 100, overdraw 409"

say "retire"
C=$(post "/v1/batches/$BATCH/retirements" "$ANN" '{"beneficiary":"ngo@example.org","quantity":450,"note":"too much"}')
[ "$C" = "409" ] || fail "retiring more than the holding answered $C"
C=$(post "/v1/batches/$BATCH/retirements" "$ANN" '{"beneficiary":"ngo@example.org","quantity":50,"note":"2026 offset"}')
[ "$C" = "201" ] || fail "retire answered $C: $(cat "$BODY")"
RET=$(J .id)
CODE=""
for _ in $(seq 1 60); do
  CODE=$(curl -sS -o /tmp/arcod-067-cert.txt -w '%{http_code}' "$BASE/v1/retirements/$RET/certificate" -H "authorization: Bearer $ANN")
  [ "$CODE" = "200" ] && break
  sleep 0.5
done
[ "$CODE" = "200" ] || fail "certificate answered $CODE"
grep -q 'CARBON RETIREMENT CERTIFICATE' /tmp/arcod-067-cert.txt || fail "certificate has no title"
grep -q "quantity: 50 tCO2e" /tmp/arcod-067-cert.txt || fail "certificate has no quantity"
C=$(get "/v1/retirements/$RET/certificate" "$BEN")
[ "$C" = "403" ] || fail "another user read the certificate: $C"
say "retire: $RET, certificate from S3, other user 403"

say "stats"
C=$(get "/v1/projects/$PROJ/stats" "$ANN")
[ "$C" = "200" ] || fail "stats answered $C"
[ "$(J .issued)" = "500" ] || fail "issued is $(J .issued)"
[ "$(J .available)" = "450" ] || fail "available is $(J .available)"
[ "$(J .retired)" = "50" ] || fail "retired is $(J .retired)"
say "stats: issued 500, available 450, retired 50"

say "clickhouse archive"
ARCHIVED=0
for _ in $(seq 1 60); do
  C=$(get "/v1/projects/$PROJ/activity" "$ANN")
  [ "$C" = "200" ] || fail "activity answered $C"
  ARCHIVED=$(J .rows)
  [ "$ARCHIVED" -ge 150 ] && break
  sleep 0.5
done
[ "$(J .transferred)" = "100" ] || fail "archived transfers $(J .transferred)"
[ "$(J .retired)" = "50" ] || fail "archived retirements $(J .retired)"
say "archive: transferred 100, retired 50, rows $ARCHIVED"

say "guard rejection"
PROJ2=$(curl -sS -X POST "$BASE/v1/projects" -H "content-type: application/json" -H "authorization: Bearer $ANN" -d '{"name":"Tampered Ridge","code":"TAM-01","country":"BR","methodology":"CDM-01","ownerEmail":"ann@example.com"}' | jq -r .id)
docker compose -f "$COMPOSE" exec -T queue redis-cli SET "msg:ranges:$PROJ2" '{"b":"[{\"batchId\":\"foreign-batch\",\"start\":1,\"end\":100}]","h":null}' >/dev/null
C=$(post "/v1/projects/$PROJ2/batches" "$ANN" '{"vintage":2022,"quantity":100}')
[ "$C" = "202" ] || fail "second project issue answered $C"
BATCH2=$(J .id)
wait_status "$BATCH2" "$ANN" rejected || fail "overlapping batch stayed $(J .batch.status)"
REASON=$(J .batch.reason)
printf '%s' "$REASON" | grep -q "overlaps batch foreign-batch" || fail "rejection reason is '$REASON'"
say "guard: overlapping $BATCH2 rejected ($REASON)"

say "mail"
LETTERS=$(mail_count)
printf '%s' "$LETTERS" | grep -q "Batch verified: KAR-01" || fail "no verified letter"
printf '%s' "$LETTERS" | grep -q "Batch rejected: TAM-01" || fail "no rejected letter"
printf '%s' "$LETTERS" | grep -q "Retirement certificate KAR-01 50 tCO2e" || fail "no certificate letter"
say "mail: verified, rejected, certificate letters in Mailpit"

say "PASS"
echo "PASS: 067-carbon-registry (node + python + go, 6 external systems)"
