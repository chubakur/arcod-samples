#!/usr/bin/env bash
# 065-signing-desk: Node edge (Postgres, Redis queue, S3, Keycloak, Mailpit),
# Go guard (Redis kv + queue) and Python auditor (Postgres + queue). The smoke
# assembles two envelopes, breaks the signing order, signs both, waits for the
# Go-sealed certificate in S3 and the Python hash chain in Postgres.
# Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8133}"
GO_PORT="${GO_PORT:-8134}"
PY_PORT="${PY_PORT:-8135}"
BASE="http://localhost:$PORT"
GO_BASE="http://localhost:$GO_PORT"
PY_BASE="http://localhost:$PY_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-065-body.json

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 250 >&2 || true; fi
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
get_public() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1"; }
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
for _ in $(seq 1 150); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" || true)" = "200" ] && break
  sleep 1
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz")" = "200" ] || fail "node service is not healthy"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$GO_BASE/healthz")" = "200" ] || fail "go service is not healthy"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$PY_BASE/healthz")" = "200" ] || fail "python service is not healthy"
echo "health: node + go + python + postgres + redis + s3 + keycloak + mailpit"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "envelope"
C=$(post_public /v1/envelopes '{"title":"Anonymous","documentText":"this must not be stored","ownerEmail":"x@y.test"}')
[ "$C" = "401" ] || fail "anonymous createEnvelope answered $C"
DOC="Master Services Agreement between Acme and Vendor. The parties agree to the terms in this document."
C=$(post /v1/envelopes "$ANN" "$(jq -nc --arg t "Master Services Agreement" --arg d "$DOC" '{title:$t,documentText:$d,ownerEmail:"ann@example.com"}')")
[ "$C" = "201" ] || fail "createEnvelope answered $C: $(cat "$BODY")"
EID=$(J .id)
SHA=$(J .documentSha)
[ "${#SHA}" = "64" ] || fail "document SHA is not 64 hex characters: $SHA"
C=$(get "/v1/envelopes/$EID" "$BEN"); [ "$C" = "403" ] || fail "another user read the envelope: $C"
say "envelope: $EID, document SHA ${SHA:0:16}..., anonymous 401, other user 403"

say "signers"
C=$(post "/v1/envelopes/$EID/signers" "$ANN" '{"name":"Alice","email":"alice@vendor.test","role":"signer"}')
[ "$C" = "201" ] || fail "addSigner alice answered $C: $(cat "$BODY")"
SID1=$(J .id); TOK1=$(J .token); POS1=$(J .position)
C=$(post "/v1/envelopes/$EID/signers" "$ANN" '{"name":"Bob","email":"bob@partner.test","role":"approver"}')
[ "$C" = "201" ] || fail "addSigner bob answered $C: $(cat "$BODY")"
SID2=$(J .id); TOK2=$(J .token); POS2=$(J .position)
[ "$POS1" = "0" ] || fail "alice position is $POS1"
[ "$POS2" = "1" ] || fail "bob position is $POS2"
C=$(post "/v1/envelopes/$EID/signers" "$BEN" '{"name":"Mallory","email":"mallory@evil.test","role":"signer"}')
[ "$C" = "403" ] || fail "another user added a signer: $C"
say "signers: alice 0, bob 1, other user 403"

say "activation"
C=$(post "/v1/envelopes/$EID/activate" "$BEN" '{}')
[ "$C" = "403" ] || fail "another user activated: $C"
C=$(post "/v1/envelopes/$EID/activate" "$ANN" '{}')
[ "$C" = "200" ] || fail "activate answered $C: $(cat "$BODY")"
[ "$(J .state)" = "active" ] || fail "envelope is $(J .state)"

say "invitations"
C=$(get_public "/v1/invitations/$TOK1")
[ "$C" = "200" ] || fail "invitation answered $C: $(cat "$BODY")"
[ "$(J .signerEmail)" = "alice@vendor.test" ] || fail "invitation signer is $(J .signerEmail)"
printf '%s' "$(J .documentText)" | grep -q "Master Services Agreement" || fail "invitation has no document text"
C=$(get_public "/v1/invitations/not-a-real-token"); [ "$C" = "404" ] || fail "unknown token answered $C"

say "order is enforced"
C=$(post_public "/v1/invitations/$TOK2/sign" '{"signature":"Bob out of turn"}')
[ "$C" = "409" ] || fail "second signer signed before the first: $C"
C=$(post_public "/v1/invitations/$TOK1/sign" '{"signature":"Alice Morozova"}')
[ "$C" = "200" ] || fail "alice signed with $C: $(cat "$BODY")"
[ "$(J .state)" = "signed" ] || fail "alice state is $(J .state)"
C=$(post_public "/v1/invitations/$TOK1/sign" '{"signature":"Alice again"}')
[ "$C" = "409" ] || fail "replay of alice signature answered $C"
C=$(get "/v1/envelopes/$EID" "$ANN"); [ "$C" = "200" ] || fail "envelope after first signature answered $C"
[ "$(J .envelope.currentIndex)" = "1" ] || fail "currentIndex is $(J .envelope.currentIndex)"
say "order: bob blocked 409, alice signed, replay 409, currentIndex 1"

say "second signature"
C=$(post_public "/v1/invitations/$TOK2/sign" '{"signature":"Bob Petrov"}')
[ "$C" = "200" ] || fail "bob signed with $C: $(cat "$BODY")"
STATE=""
for _ in $(seq 1 120); do
  C=$(get "/v1/envelopes/$EID" "$ANN")
  [ "$C" = "200" ] || fail "envelope poll answered $C"
  STATE=$(J .envelope.state)
  [ "$STATE" = "completed" ] && break
  sleep 0.25
done
[ "$STATE" = "completed" ] || fail "envelope stayed $STATE"
[ "$(J '.signers | length')" = "2" ] || fail "signer list is $(J '.signers | length')"
say "second signature: envelope completed"

say "certificate"
curl -sS -D /tmp/arcod-065-headers -o /tmp/arcod-065-cert.txt "$BASE/v1/envelopes/$EID/certificate" -H "authorization: Bearer $ANN"
grep -qi '^content-type: text/plain' /tmp/arcod-065-headers || fail "certificate is not text/plain"
grep -q '^SIGNING CERTIFICATE' /tmp/arcod-065-cert.txt || fail "certificate has no header"
grep -q "$SHA" /tmp/arcod-065-cert.txt || fail "certificate has no document SHA"
grep -q 'alice@vendor.test' /tmp/arcod-065-cert.txt || fail "certificate has no alice"
grep -q 'bob@partner.test' /tmp/arcod-065-cert.txt || fail "certificate has no bob"
C=$(get "/v1/envelopes/$EID/certificate" "$BEN"); [ "$C" = "403" ] || fail "another user downloaded the certificate: $C"
say "certificate: text/plain from S3, both signers, other user 403"

say "go guard"
SEEN=""
for _ in $(seq 1 80); do
  C=$(get_go "/v1/stats/$EID")
  [ "$C" = "200" ] || fail "go stats answered $C"
  SEEN=$(J .seen)
  [ "$SEEN" -ge 2 ] && break
  sleep 0.25
done
[ "$SEEN" -ge 2 ] || fail "guard saw $SEEN signatures"
[ "$(J .flagged)" = "0" ] || fail "guard flagged $(J .flagged) signatures"
LAST=$(J .lastHash)
[ "${#LAST}" = "64" ] || fail "guard lastHash is ${#LAST} characters"
say "guard: saw $SEEN, flagged 0, last hash ${LAST:0:16}..."

say "python audit"
COUNT=0
for _ in $(seq 1 120); do
  C=$(get_py "/v1/audit/$EID")
  [ "$C" = "200" ] || fail "audit answered $C"
  COUNT=$(J .count)
  [ "$COUNT" -ge 6 ] && break
  sleep 0.25
done
[ "$COUNT" -ge 6 ] || fail "audit has only $COUNT entries"
[ "$(J .valid)" = "true" ] || fail "audit chain is not valid"
[ "$(J '.entries[0].seq')" = "1" ] || fail "first audit seq is $(J '.entries[0].seq')"
say "audit: $COUNT chained entries, valid true"

say "reminder"
C=$(post /v1/envelopes "$ANN" "$(jq -nc --arg t "Reminder contract" --arg d "$DOC" '{title:$t,documentText:$d,ownerEmail:"ann@example.com"}')")
[ "$C" = "201" ] || fail "reminder envelope answered $C"
REID=$(J .id)
C=$(post "/v1/envelopes/$REID/signers" "$ANN" '{"name":"Carol","email":"carol@vendor.test","role":"signer"}')
[ "$C" = "201" ] || fail "carol signer answered $C"
C=$(post "/v1/envelopes/$REID/activate" "$ANN" '{}')
[ "$C" = "200" ] || fail "reminder activate answered $C"
REMINDER=""
for _ in $(seq 1 40); do
  REMINDER=$(mail_count)
  printf '%s' "$REMINDER" | grep -q "Reminder: Reminder contract" && break
  sleep 0.5
done
printf '%s' "$REMINDER" | grep -q "Reminder: Reminder contract" || fail "reminder letter is not in mailpit"
say "reminder: delayed job mailed carol"

say "decline"
C=$(post /v1/envelopes "$ANN" "$(jq -nc --arg t "Decline contract" --arg d "$DOC" '{title:$t,documentText:$d,ownerEmail:"ann@example.com"}')")
[ "$C" = "201" ] || fail "decline envelope answered $C"
DEID=$(J .id)
C=$(post "/v1/envelopes/$DEID/signers" "$ANN" '{"name":"Dave","email":"dave@vendor.test","role":"witness"}')
[ "$C" = "201" ] || fail "dave signer answered $C"
DTOK=$(J .token)
C=$(post "/v1/envelopes/$DEID/activate" "$ANN" '{}')
[ "$C" = "200" ] || fail "decline activate answered $C"
C=$(post_public "/v1/invitations/$DTOK/decline" '{"reason":"terms are wrong"}')
[ "$C" = "200" ] || fail "decline answered $C: $(cat "$BODY")"
[ "$(J .state)" = "declined" ] || fail "declined envelope is $(J .state)"
LETTERS=$(mail_count)
printf '%s' "$LETTERS" | grep -q "Declined: Decline contract" || fail "decline letter is not in mailpit"
say "decline: envelope declined, owner mailed"

say "mail"
LETTERS=$(mail_count)
printf '%s' "$LETTERS" | grep -q "Signature requested: Master Services Agreement" || fail "invitation letter is missing"
printf '%s' "$LETTERS" | grep -q "Completed: Master Services Agreement" || fail "completion letter is missing"
say "mail: invitation, completion and decline letters present"

say "PASS"
echo "PASS: 065-signing-desk (node + go + python, 5 external systems)"
