#!/usr/bin/env bash
# 080-data-room: a due-diligence vault with streaming uploads, a Go streaming
# inspector, a Python CSV indexer and a Node saga.
# Six systems: Postgres, Redis (queue + kv + stream), MinIO/S3, ClickHouse,
# Keycloak, Mailpit. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT=8090
INSPECTOR_PORT=8091
INDEXER_PORT=8092
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="$(printenv ARCOD_JS || true)"
BODY=/tmp/arcod-080-body.json
LOG=/tmp/arcod-080.log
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
post() { local data="${3-}"; [ -n "$data" ] || data='{}'; curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer $2" --data-binary "$data"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer $2"; }
ws_status() {
  curl -s -o /dev/null -w "%{http_code}" --max-time 2 \
    -H "Connection: Upgrade" -H "Upgrade: websocket" \
    -H "Sec-WebSocket-Version: 13" -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
    "$@" || true
}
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
wait_phase() {
  local id="$1" want="$2" phase=""
  for _ in $(seq 1 90); do
    get "/v1/documents/$id" "$ANN" >/dev/null
    phase="$(J .phase)"
    [ "$phase" = "$want" ] && return 0
    [ "$phase" = "failed" ] && fail "document $id failed"
    sleep 1
  done
  fail "document $id stayed $phase, wanted $want"
}
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 220 >&2 || true
    tail -80 "$LOG" >&2 || true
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
wait_health "http://localhost:$INSPECTOR_PORT/v1/ping" "go inspector"
wait_health "http://localhost:$INDEXER_PORT/v1/ping" "python indexer"
say "health: node + go + python + postgres + redis + s3 + clickhouse + keycloak + mailpit"

ANN="$(token ann)"
BEN="$(token ben)"
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "anonymous create is 401"
STATUS=$(post /v1/rooms none '{"name":"x"}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS"

say "create a room"
STATUS=$(post /v1/rooms "$ANN" '{"name":"Project Atlas"}')
[ "$STATUS" = "201" ] || fail "createRoom answered $STATUS: $(cat "$BODY")"
ROOM="$(J .id)"
[ -n "$ROOM" ] && [ "$ROOM" != "null" ] || fail "no room id"
echo "room $ROOM"

say "upload a flagged document with a comma and a quote in the title"
node -e "
const fs = require('fs');
const content = Buffer.from('MALWARE sample for the inspector\n');
fs.writeFileSync('/tmp/arcod-080-flag.json', JSON.stringify({
  title: 'Deal, \"Atlas\" memo', filename: 'atlas.txt', contentType: 'text/plain',
  content: content.toString('base64')
}));
"
STATUS=$(post "/v1/rooms/$ROOM/documents" "$ANN" "@/tmp/arcod-080-flag.json")
[ "$STATUS" = "201" ] || fail "flagged upload answered $STATUS: $(cat "$BODY")"
FLAG="$(J .id)"

say "upload an 8.5 MiB binary object in an 11.9 MB JSON body (multipart path)"
node -e "
const fs = require('fs');
const size = 8.5 * 1024 * 1024;
const buf = Buffer.alloc(size);
let x = 7;
for (let i = 0; i < buf.length; i += 1) { x = (x * 1103515245 + 12345) & 0x7fffffff; buf[i] = x & 0xff; }
fs.writeFileSync('/tmp/arcod-080-big.bin', buf);
fs.writeFileSync('/tmp/arcod-080-big.json', JSON.stringify({
  title: 'Big deal memo', filename: 'big.bin', contentType: 'application/octet-stream',
  content: buf.toString('base64')
}));
"
BODY_BYTES=$(wc -c < /tmp/arcod-080-big.json | tr -d ' ')
[ "$BODY_BYTES" -gt 65536 ] || fail "the test body is not over the old limit"
STATUS=$(post "/v1/rooms/$ROOM/documents" "$ANN" "@/tmp/arcod-080-big.json")
[ "$STATUS" = "201" ] || fail "big upload ($BODY_BYTES bytes) answered $STATUS: $(cat "$BODY")"
BIG="$(J .id)"
[ "$(J .sha256)" = "$(shasum -a 256 /tmp/arcod-080-big.bin | cut -d' ' -f1)" ] || fail "upload digest differs"
echo "uploaded $BODY_BYTES bytes of JSON"

say "the Go inspector streams the object: phases clean / flagged, digests agree"
wait_phase "$BIG" clean
wait_phase "$FLAG" flagged
get "/v1/documents/$BIG" "$ANN" >/dev/null
[ "$(J .digestMatch)" = "true" ] || fail "Node and Go digests differ"
[ "$(J .sizeBytes)" = "8912896" ] || fail "size is $(J .sizeBytes)"
[ "$(J .inspectorSha256)" = "$(J .sha256)" ] || fail "inspector digest differs"
echo "digest $(J .sha256)"

say "download is byte-identical and streams back"
STATUS=$(curl -sS -o /tmp/arcod-080-down.bin -w "%{http_code}" "$BASE/v1/documents/$BIG/content" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "download answered $STATUS"
cmp -s /tmp/arcod-080-big.bin /tmp/arcod-080-down.bin || fail "downloaded bytes differ"
echo "downloaded $(wc -c < /tmp/arcod-080-down.bin | tr -d ' ') bytes"

say "the audit has both writes; the flagged document mailed once"
get "/v1/rooms/$ROOM/audit" "$ANN" >/dev/null
UPLOADS=$(jq '[.[] | select(.kind == "uploaded")] | length' "$BODY")
SCANS=$(jq '[.[] | select(.kind == "scanned")] | length' "$BODY")
[ "$UPLOADS" = "2" ] || fail "audit uploads=$UPLOADS"
[ "$SCANS" -ge 2 ] || fail "audit scans=$SCANS"
[ "$(mail_count 'flagged')" = "1" ] || fail "flagged mail count is $(mail_count 'flagged')"

say "a rescan re-delivers the verdict; the TTL counter keeps it from mailing twice"
STATUS=$(post "/v1/documents/$FLAG/rescan" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "rescan answered $STATUS"
sleep 4
get "/v1/documents/$FLAG" "$ANN" >/dev/null
[ "$(J .phase)" = "flagged" ] || fail "rescan moved the phase to $(J .phase)"
[ "$(mail_count 'flagged')" = "1" ] || fail "rescan mailed again: $(mail_count 'flagged')"
TTL="$(docker compose -f "$COMPOSE" exec -T queue redis-cli TTL "scan:$FLAG" | tr -d '\r')"
[ "$TTL" -gt 0 ] && [ "$TTL" -le 900 ] || fail "dedupe counter ttl is $TTL"
echo "still one flagged mail, counter ttl $TTL"

say "publish saga: internal ops seal, certify, announce"
STATUS=$(post "/v1/documents/$BIG/publish" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "publish answered $STATUS"
wait_phase "$BIG" published
STATUS=$(get "/v1/documents/$BIG/certificate" "$ANN")
[ "$STATUS" = "200" ] || fail "certificate answered $STATUS"
[ "$(J .digest)" = "$(shasum -a 256 /tmp/arcod-080-big.bin | cut -d' ' -f1)" ] || fail "certificate digest differs"
echo "published and certified"

say "websocket: ?token= and the header both open the room, a stranger gets 403"
[ "$(ws_status "$BASE/ws?topic=room:$ROOM")" = "401" ] || fail "anonymous ws opened"
[ "$(ws_status "$BASE/ws?topic=room:$ROOM&token=$ANN")" = "101" ] || fail "?token= ws refused"
[ "$(ws_status -H "authorization: Bearer $ANN" "$BASE/ws?topic=room:$ROOM")" = "101" ] || fail "header ws refused"
[ "$(ws_status "$BASE/ws?topic=room:00000000-0000-0000-0000-000000000000&token=$BEN")" = "403" ] || fail "stranger ws opened"
echo "ws 401 / 101 / 101 / 403"

say "Python csv manifest: comma and quote survive, totals are right"
STATUS=$(post "/v1/rooms/$ROOM/manifest" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "requestManifest answered $STATUS"
MANIFEST=""
for _ in $(seq 1 60); do
  STATUS=$(curl -sS -o /tmp/arcod-080-manifest.csv -w "%{http_code}" "$BASE/v1/rooms/$ROOM/manifest" -H "authorization: Bearer $ANN")
  [ "$STATUS" = "200" ] && { MANIFEST=yes; break; }
  sleep 1
done
[ -n "$MANIFEST" ] || fail "manifest never appeared (last status $STATUS)"
head -1 /tmp/arcod-080-manifest.csv | grep -q '^id,title,filename,phase,sizeBytes,sha256' || fail "manifest header is not csv"
grep -q '""Atlas"" memo' /tmp/arcod-080-manifest.csv || fail "csv quoting lost the title"
LINES=$(wc -l < /tmp/arcod-080-manifest.csv | tr -d ' ')
[ "$LINES" = "3" ] || fail "manifest has $LINES lines"
echo "manifest: 1 header + 2 documents, quoted title"

say "stats and mail"
STATUS=$(get /v1/stats "$ANN")
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .documents)" = "2" ] || fail "documents $(J .documents)"
[ "$(J .published)" = "1" ] || fail "published $(J .published)"
[ "$(J .flagged)" = "1" ] || fail "flagged $(J .flagged)"
[ "$(J .bytes)" = "8912929" ] || fail "bytes $(J .bytes)"
[ "$(mail_count 'manifest')" -ge 1 ] || fail "manifest mail missing"
echo "stats: 2 documents, 1 published, 1 flagged, $(J .bytes) bytes"

say "PASS: 3 runtimes, 6 systems, 4 consumers, streaming S3, saga with internal ops, csv manifest"
