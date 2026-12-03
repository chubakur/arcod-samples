#!/usr/bin/env bash
# 072-teamroom: Keycloak users, Postgres rooms/comments/presence, S3
# attachments and archive, Redis queues + counters + websocket pub/sub,
# Mailpit letters. Node API + Go archiver + Python tally.
#
# The smoke creates a room, invites and joins a member, pushes a comment over
# a real websocket, uploads and downloads an attachment, renews presence,
# archives the room through the Go worker, asks Python for a digest and reads
# both letters. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
ARCHIVER_PORT="$((PORT + 1))"
TALLY_PORT="$((PORT + 2))"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-072-body.json
MAIL=/tmp/arcod-072-mail.json
MSG=/tmp/arcod-072-msg.json
WS_LOG=/tmp/arcod-072-ws.txt

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }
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
post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer ${2:-none}" -d "$3"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }

cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 160 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo built

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
for url in "$BASE/healthz" "http://localhost:$ARCHIVER_PORT/healthz" "http://localhost:$TALLY_PORT/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url is not healthy"
done
echo "health: node + go + python + postgres + redis + s3 + keycloak + mailpit"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "anonymous create is 401"
STATUS=$(post /v1/rooms none '{"title":"Nope","slug":"nope"}')
[ "$STATUS" = "401" ] || fail "anonymous create answered $STATUS"
echo "401 Unauthorized"

say "owner creates a room"
STATUS=$(post /v1/rooms "$ANN" '{"title":"Launch Plan","slug":"launch-plan"}')
[ "$STATUS" = "201" ] || fail "createRoom answered $STATUS: $(cat "$BODY")"
ROOM=$(J .id)
OWNER_EMAIL=$(J .ownerEmail)
[ "$OWNER_EMAIL" = "ann@example.com" ] || fail "owner email is '$OWNER_EMAIL'"
[ "$(J .phase)" = "open" ] || fail "new room is not open"
echo "room $ROOM owned by $OWNER_EMAIL"

say "duplicate slug is 409"
STATUS=$(post /v1/rooms "$ANN" '{"title":"Launch Again","slug":"launch-plan"}')
[ "$STATUS" = "409" ] || fail "duplicate slug answered $STATUS"
echo "409 Conflict"

say "a stranger cannot comment"
STATUS=$(post "/v1/rooms/$ROOM/comments" "$BEN" '{"text":"let me in"}')
[ "$STATUS" = "403" ] || fail "stranger comment answered $STATUS"
echo "403 Forbidden"

say "the owner invites ben and the letter carries a code"
STATUS=$(post "/v1/rooms/$ROOM/invites" "$ANN" '{"email":"ben@example.com"}')
[ "$STATUS" = "200" ] || fail "invite answered $STATUS: $(cat "$BODY")"
[ "$(J .sent)" = "true" ] || fail "invite did not report sent"
INVITE_ID=""
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  INVITE_ID=$(jq -r '[.messages[] | select(.Subject | contains("Join Launch Plan"))][0].ID // empty' "$MAIL")
  [ -n "$INVITE_ID" ] && break
  sleep 0.5
done
[ -n "$INVITE_ID" ] || fail "invite letter was not delivered"
mail_api "/api/v1/message/$INVITE_ID" > "$MSG"
CODE=$(jq -r '.Text' "$MSG" | grep -Eo 'code: [0-9a-zA-Z]+' | head -1 | cut -d' ' -f2)
[ -n "$CODE" ] || fail "invite letter carries no code"
echo "code delivered to ben"

say "a wrong code is refused, the mailed one joins"
STATUS=$(post "/v1/rooms/$ROOM/join" "$BEN" '{"code":"wrong"}')
[ "$STATUS" = "403" ] || fail "wrong code answered $STATUS"
STATUS=$(post "/v1/rooms/$ROOM/join" "$BEN" "{\"code\":\"$CODE\"}")
[ "$STATUS" = "201" ] || fail "join answered $STATUS: $(cat "$BODY")"
BEN_MEMBER=$(J .id)
[ "$(J .userId)" != "" ] || fail "join lost the user"
echo "ben joined as $BEN_MEMBER"

say "a second join is idempotent"
STATUS=$(post "/v1/rooms/$ROOM/join" "$BEN" "{\"code\":\"$CODE\"}")
[ "$STATUS" = "201" ] || fail "second join answered $STATUS"
[ "$(J .id)" = "$BEN_MEMBER" ] || fail "second join made another member"
echo "same member row"

say "a websocket subscribes to the room topic"
rm -f "$WS_LOG"
node -e '
const [room, port, out] = process.argv.slice(1);
const fs = require("fs");
const ws = new WebSocket("ws://localhost:" + port + "/ws?topic=room:" + room);
const timer = setTimeout(() => { try { fs.writeFileSync(out, "timeout"); } catch {} process.exit(1); }, 15000);
ws.onmessage = (e) => {
  const m = JSON.parse(e.data);
  if (m.type === "ready") fs.writeFileSync(out, "ready");
  if (m.type === "comment") { clearTimeout(timer); fs.writeFileSync(out, "comment:" + m.mentions); ws.close(); process.exit(0); }
};
ws.onerror = () => { try { fs.writeFileSync(out, "error"); } catch {} process.exit(1); };
' "$ROOM" "$PORT" "$WS_LOG" &
WS_PID=$!
for _ in $(seq 1 40); do [ -s "$WS_LOG" ] && break; sleep 0.25; done
grep -q ready "$WS_LOG" 2>/dev/null || fail "websocket did not subscribe (log: $(cat "$WS_LOG" 2>/dev/null))"
echo "websocket subscribed"

say "a member comment reaches the socket"
STATUS=$(post "/v1/rooms/$ROOM/comments" "$BEN" '{"text":"hello @ann and @ben, please review"}')
[ "$STATUS" = "201" ] || fail "comment answered $STATUS: $(cat "$BODY")"
[ "$(J .mentions)" = "2" ] || fail "mentions counted $(J .mentions), want 2"
COMMENT=$(J .id)
wait "$WS_PID" || true
grep -q 'comment:2' "$WS_LOG" || fail "websocket did not receive the comment (log: $(cat "$WS_LOG" 2>/dev/null))"
echo "comment $COMMENT delivered live"

say "an attachment lands in S3 and comes back byte for byte"
STATUS=$(post "/v1/rooms/$ROOM/attachments" "$ANN" '{"name":"notes.txt","content":"line one\nline two"}')
[ "$STATUS" = "201" ] || fail "upload answered $STATUS: $(cat "$BODY")"
ATTACHMENT=$(J .id)
[ "$(J .size)" = "17" ] || fail "upload size is $(J .size), want 17"
STATUS=$(curl -sS -o /tmp/arcod-072-att.txt -w "%{http_code}" "$BASE/v1/rooms/$ROOM/attachments/$ATTACHMENT" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "attachment download answered $STATUS"
[ "$(cat /tmp/arcod-072-att.txt)" = "line one
line two" ] || fail "attachment body changed"
echo "attachment $ATTACHMENT round-tripped"

say "presence counts two live users"
STATUS=$(post "/v1/rooms/$ROOM/presence" "$ANN" '{}')
[ "$STATUS" = "200" ] || fail "ann heartbeat answered $STATUS"
STATUS=$(post "/v1/rooms/$ROOM/presence" "$BEN" '{}')
[ "$STATUS" = "200" ] || fail "ben heartbeat answered $STATUS"
[ "$(J .online)" = "2" ] || fail "presence online is $(J .online), want 2"
STATUS=$(get "/v1/rooms/$ROOM/presence" "$BEN")
[ "$STATUS" = "200" ] || fail "presence read answered $STATUS"
[ "$(J .online)" = "2" ] || fail "presence read online is $(J .online), want 2"
echo "online: $(J '(.users | join(","))')"

say "the owner archives the room"
STATUS=$(post "/v1/rooms/$ROOM/archive" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "archive answered $STATUS: $(cat "$BODY")"
[ "$(J .queued)" = "true" ] || fail "archive did not queue"
ARCHIVED=""
for _ in $(seq 1 80); do
  STATUS=$(get "/v1/rooms/$ROOM" "$ANN")
  PHASE=$(J .phase 2>/dev/null || true)
  if [ "$PHASE" = "archived" ]; then ARCHIVED=1; break; fi
  sleep 0.5
done
[ -n "$ARCHIVED" ] || fail "the Go archiver did not finish"
HASH=$(J .archiveHash)
echo "$HASH" | grep -Eq '^[0-9a-f]{64}$' || fail "archive hash is '$HASH'"
KEY=$(J .archiveKey)
[ "$KEY" = "archives/$ROOM.md" ] || fail "archive key is '$KEY'"
echo "archived: $KEY ($(J .archiveBytes) bytes)"

say "the snapshot is served as markdown"
STATUS=$(curl -sS -D /tmp/arcod-072-arch.h -o /tmp/arcod-072-arch.md -w "%{http_code}" "$BASE/v1/rooms/$ROOM/archive" -H "authorization: Bearer $ANN")
[ "$STATUS" = "200" ] || fail "archive download answered $STATUS"
grep -qi 'content-type: text/markdown' /tmp/arcod-072-arch.h || fail "archive is not markdown"
grep -q '# Launch Plan' /tmp/arcod-072-arch.md || fail "archive lost the title"
grep -q 'hello @ann and @ben' /tmp/arcod-072-arch.md || fail "archive lost the comment"
grep -q 'notes.txt' /tmp/arcod-072-arch.md || fail "archive lost the attachment"
echo "snapshot has title, comment and attachment"

say "the archive letter is in Mailpit"
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  grep -q 'Archive ready: Launch Plan' "$MAIL" && break
  sleep 0.5
done
grep -q 'Archive ready: Launch Plan' "$MAIL" || fail "archive letter was not delivered"
echo "archive letter delivered"

say "the owner asks Python for a digest"
STATUS=$(post "/v1/rooms/$ROOM/digest" "$ANN" '{}')
[ "$STATUS" = "202" ] || fail "digest answered $STATUS: $(cat "$BODY")"
DIGEST=""
for _ in $(seq 1 80); do
  STATUS=$(get "/v1/rooms/$ROOM" "$ANN")
  DIGEST=$(J .digest 2>/dev/null || true)
  if printf '%s' "$DIGEST" | grep -q 'comments=1' && printf '%s' "$DIGEST" | grep -q 'attachments=1'; then break; fi
  DIGEST=""
  sleep 0.5
done
[ -n "$DIGEST" ] || fail "the Python digest did not arrive"
printf '%s' "$DIGEST" | grep -q 'mentions=2' || fail "digest lost the mention count: $DIGEST"
echo "digest: comments=1 mentions=2 attachments=1"

say "the digest letter is in Mailpit"
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  grep -q 'Digest: Launch Plan' "$MAIL" && break
  sleep 0.5
done
grep -q 'Digest: Launch Plan' "$MAIL" || fail "digest letter was not delivered"
DIGEST_ID=$(jq -r '[.messages[] | select(.Subject | contains("Digest: Launch Plan"))][0].ID // empty' "$MAIL")
mail_api "/api/v1/message/$DIGEST_ID" > "$MSG"
jq -r '.Text' "$MSG" | grep -q 'attachments=1' || fail "digest letter lost the counters"
echo "digest letter delivered"

say "stats"
STATUS=$(get /v1/stats)
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .rooms)" = "1" ] || fail "rooms is $(J .rooms)"
[ "$(J .comments)" = "1" ] || fail "comments is $(J .comments)"
[ "$(J .attachments)" = "1" ] || fail "attachments is $(J .attachments)"
[ "$(J .archived)" = "1" ] || fail "archived is $(J .archived)"
[ "$(J .online)" = "2" ] || fail "online is $(J .online)"
echo "$(cat "$BODY")"

say "a comment after the freeze is refused"
STATUS=$(post "/v1/rooms/$ROOM/comments" "$BEN" '{"text":"too late"}')
[ "$STATUS" = "403" ] || fail "late comment answered $STATUS"
echo "403 Forbidden"

say "unknown room is 404"
STATUS=$(get /v1/rooms/00000000-0000-0000-0000-000000000000 "$ANN")
[ "$STATUS" = "404" ] || fail "unknown room answered $STATUS"
echo "404 NotFound"

say "no dead letters"
DEAD=$(docker compose -f "$COMPOSE" exec -T queue sh -c 'for k in $(redis-cli --scan --pattern "arcod:q:*:dead"); do echo "$k"; done' | tr -d "\r")
[ -z "$DEAD" ] || fail "dead letters: $DEAD"
echo "none"

printf "\nPASS: 072-teamroom\n"
