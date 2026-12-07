#!/usr/bin/env bash
# 078-backup-vault: content-addressed snapshots with a Go chunker and a Python
# verifier. Five systems: Postgres, Redis, MinIO/S3, Keycloak, Mailpit.
#
# The smoke proves the whole pipeline on a clean stack: upload -> Go chunks ->
# Python verifies every chunk from S3 -> Node finalizes -> restore is rebuilt
# from chunks and the downloaded bytes match the original digest. It also
# shows dedup: a second snapshot with one changed line stores only the changed
# chunk. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8098
CHUNKER_PORT=8099
VERIFIER_PORT=8100
BASE="http://localhost:$PORT"
CHUNKER_BASE="http://localhost:$CHUNKER_PORT"
VERIFIER_BASE="http://localhost:$VERIFIER_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-078-body.json
SRC1=/tmp/arcod-078-src1.txt
SRC2=/tmp/arcod-078-src2.txt
RESTORED=/tmp/arcod-078-restored.bin
SNAP_BODY=/tmp/arcod-078-request.json
LOG=/tmp/arcod-078.log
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
" "$1" 2>/dev/null | tr -d "\n"
}
post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" -d "$3"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }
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

cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 220 >&2 || true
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
say "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" build >/dev/null
echo built

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
wait_health "$BASE/healthz" "api"
wait_health "$CHUNKER_BASE/v1/ping" "go chunker"
wait_health "$VERIFIER_BASE/v1/ping" "python verifier"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit"

ANN="$(token ann)"
[ -n "$ANN" ] || fail "no token for ann"

say "anonymous create is 401, not a schema 400"
STATUS=$(post /v1/sources none '{}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS"
echo "401 Unauthorized"

say "create a source"
STATUS=$(post /v1/sources "$ANN" '{"name":"ledger-archive","description":"nightly ledger dumps"}')
[ "$STATUS" = "201" ] || fail "createSource answered $STATUS: $(cat "$BODY")"
SOURCE_ID="$(J .id)"
[ -n "$SOURCE_ID" ] && [ "$SOURCE_ID" != "null" ] || fail "no source id"
echo "source $SOURCE_ID"

say "generate two near-identical snapshots"
node -e "
const fs = require('fs');
let s = '';
for (let i = 0; i < 700; i += 1) s += 'row ' + i + ' payment ledger archive line with stable text and a checksum tail\n';
fs.writeFileSync(process.argv[1], s);
fs.writeFileSync(process.argv[2], s.replace('row 350 ', 'row 650 '));
" "$SRC1" "$SRC2"
SIZE1=$(wc -c < "$SRC1" | tr -d ' ')
echo "first snapshot: $SIZE1 bytes"

say "snapshot 1 -> queue -> Go chunks -> Python verifies -> Node finalizes"
node -e "process.stdout.write(JSON.stringify({content: require('fs').readFileSync(process.argv[1], 'utf8')}))" "$SRC1" > "$SNAP_BODY"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE/v1/sources/$SOURCE_ID/snapshots" \
  -H "content-type: application/json" -H "authorization: Bearer $ANN" --data-binary @"$SNAP_BODY")
[ "$STATUS" = "202" ] || fail "createSnapshot answered $STATUS: $(cat "$BODY")"
SNAP1="$(J .id)"
DIGEST1="$(J .wholeDigest)"
DIGEST_LEN=$(printf %s "$DIGEST1" | wc -c | tr -d ' ')
[ "$DIGEST_LEN" = "64" ] || fail "whole digest is $DIGEST_LEN chars"
echo "snapshot $SNAP1 digest $DIGEST1"

PHASE=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/snapshots/$SNAP1" "$ANN")
  [ "$STATUS" = "200" ] || fail "getSnapshot answered $STATUS"
  PHASE="$(J .phase)"
  [ "$PHASE" = "verified" ] && break
  [ "$PHASE" = "failed" ] && fail "snapshot failed"
  sleep 1
done
[ "$PHASE" = "verified" ] || fail "snapshot stayed $PHASE"
CHUNKS1="$(J .chunkCount)"
STORED1="$(J .storedBytes)"
SAVED1="$(J .savedBytes)"
[ "$CHUNKS1" -ge 2 ] || fail "expected several chunks, got $CHUNKS1"
[ "$STORED1" -eq "$SIZE1" ] || fail "first snapshot stored $STORED1 of $SIZE1 bytes"
[ "$SAVED1" -eq 0 ] || fail "first snapshot claims $SAVED1 saved bytes"
echo "verified: $CHUNKS1 chunks, $STORED1 bytes stored, $SAVED1 saved"

say "snapshot 2: one changed line, only the changed chunk is stored"
node -e "process.stdout.write(JSON.stringify({content: require('fs').readFileSync(process.argv[1], 'utf8')}))" "$SRC2" > "$SNAP_BODY"
STATUS=$(curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE/v1/sources/$SOURCE_ID/snapshots" \
  -H "content-type: application/json" -H "authorization: Bearer $ANN" --data-binary @"$SNAP_BODY")
[ "$STATUS" = "202" ] || fail "second createSnapshot answered $STATUS: $(cat "$BODY")"
SNAP2="$(J .id)"
PHASE=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/snapshots/$SNAP2" "$ANN")
  [ "$STATUS" = "200" ] || fail "getSnapshot 2 answered $STATUS"
  PHASE="$(J .phase)"
  [ "$PHASE" = "verified" ] && break
  [ "$PHASE" = "failed" ] && fail "second snapshot failed"
  sleep 1
done
[ "$PHASE" = "verified" ] || fail "second snapshot stayed $PHASE"
STORED2="$(J .storedBytes)"
SAVED2="$(J .savedBytes)"
[ "$SAVED2" -gt 0 ] || fail "dedup saved nothing: stored $STORED2"
[ "$STORED2" -lt "$SIZE1" ] || fail "second snapshot stored the whole file: $STORED2"
echo "second: $STORED2 stored, $SAVED2 saved by dedup"

say "stats aggregate"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .verified)" -ge 2 ] || fail "stats verified: $(J .verified)"
[ "$(J .savedBytes)" -ge "$SAVED2" ] || fail "stats savedBytes: $(J .savedBytes)"
echo "verified=$(J .verified) stored=$(J .storedBytes) saved=$(J .savedBytes) dedup=$(J .dedupPercent)%"

say "restore snapshot 1 from chunks"
STATUS=$(post "/v1/snapshots/$SNAP1/restores" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "requestRestore answered $STATUS: $(cat "$BODY")"
RESTORE_ID="$(J .id)"
RESTORE_PHASE=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/restores/$RESTORE_ID" "$ANN")
  [ "$STATUS" = "200" ] || fail "getRestore answered $STATUS"
  RESTORE_PHASE="$(J .phase)"
  [ "$RESTORE_PHASE" = "ready" ] && break
  [ "$RESTORE_PHASE" = "failed" ] && fail "restore failed"
  sleep 1
done
[ "$RESTORE_PHASE" = "ready" ] || fail "restore stayed $RESTORE_PHASE"
[ "$(J .digest)" = "$DIGEST1" ] || fail "restore digest mismatch: $(J .digest)"
[ "$(J .sizeBytes)" -eq "$SIZE1" ] || fail "restore size: $(J .sizeBytes)"

say "download and compare the restored bytes"
STATUS=$(curl -sS -o "$RESTORED" -w "%{http_code}" "$BASE/v1/restores/$RESTORE_ID/download" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "download answered $STATUS"
WANT=$(shasum -a 256 "$SRC1" | awk '{print $1}')
GOT=$(shasum -a 256 "$RESTORED" | awk '{print $1}')
[ "$WANT" = "$GOT" ] || fail "restored bytes differ: $GOT != $WANT"
echo "sha256 $GOT matches the original"

say "mailpit saw the verification and restore letters"
MAIL_COUNT="$(mail_api /api/v1/messages | jq -r '.total // (.messages | length) // 0')"
[ "$MAIL_COUNT" -ge 2 ] || fail "mailpit messages: $MAIL_COUNT"
echo "messages: $MAIL_COUNT"

say "PASS: 3 runtimes, 5 systems, 2 consumers, dedup and byte-exact restore"
