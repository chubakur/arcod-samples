#!/usr/bin/env bash
# 071-identity-vault: Node API (Postgres, Redis queue, Mailpit, hash), Go
# issuer (HMAC tokens) and Python risk consumer (Redis counters, leak check,
# hash chain). The smoke registers an account, rejects a duplicate and a bad
# password, logs in, resets the password through a letter, revokes the old
# sessions, verifies a token with the issuer, drives the risk consumer past
# the alert threshold and checks the counters. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT="${PORT:-8092}"
ISSUER_PORT="$((PORT + 1))"
RISK_PORT="$((PORT + 2))"
BASE="http://localhost:$PORT"
ISSUER="http://localhost:$ISSUER_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
BODY=/tmp/arcod-071-body.json
MAIL=/tmp/arcod-071-mail.json
MSG=/tmp/arcod-071-msg.json
LEAK_PORT="${LEAK_PORT:-9095}"
MOCK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }
code() { printf '%s' "$1"; }

cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 120 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H 'content-type: application/json' -d "$2"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
arcod check | tail -2

say "build"
arcod build --impl --port "$PORT" >/dev/null
echo built

say "leak mock on :$LEAK_PORT"
pkill -f 'mock/leak.mjs' >/dev/null 2>&1 || true
node mock/leak.mjs >/tmp/arcod-071-leak.log 2>&1 & MOCK_PID=$!
for _ in $(seq 1 40); do
  if [ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$LEAK_PORT/healthz" 2>/dev/null || true)" = "200" ]; then break; fi
  sleep 0.25
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$LEAK_PORT/healthz" 2>/dev/null || true)" = "200" ] || fail "leak mock did not start"

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
for url in "$BASE/healthz" "$ISSUER/healthz" "http://localhost:$RISK_PORT/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url did not become healthy"
done
echo "api :$PORT, issuer :$ISSUER_PORT, risk :$RISK_PORT"

say "issuer signs and verifies"
ISSUED=$(curl -sS -X POST "$ISSUER/v1/issue" -H 'content-type: application/json' -d '{"userId":"probe-user","ttlSeconds":60}')
echo "$ISSUED" | grep -q '"token"' || fail "issuer did not answer a token"
PROBE_TOKEN=$(printf '%s' "$ISSUED" | jq -r .token)
VERIFIED=$(curl -sS -X POST "$ISSUER/v1/verify" -H 'content-type: application/json' -d "{\"token\":\"$PROBE_TOKEN\"}")
[ "$(printf '%s' "$VERIFIED" | jq -r .valid)" = "true" ] || fail "issuer refused its own token"
[ "$(printf '%s' "$VERIFIED" | jq -r .userId)" = "probe-user" ] || fail "issuer lost the user id"
echo "token verified for probe-user"

say "register alice"
STATUS=$(post /v1/register '{"email":"alice@example.com","password":"correct-horse","name":"Alice"}')
[ "$STATUS" = "201" ] || fail "register answered $STATUS: $(cat "$BODY")"
ALICE_ID=$(J .id)
ALICE_EMAIL=$(J .email)
[ "$ALICE_EMAIL" = "alice@example.com" ] || fail "register lost the email"
[ "$(J .status)" = "active" ] || fail "new account is not active"
echo "alice $ALICE_ID"

say "duplicate register is 409"
STATUS=$(post /v1/register '{"email":"alice@example.com","password":"correct-horse","name":"Alice"}')
[ "$STATUS" = "409" ] || fail "duplicate register answered $STATUS"
[ "$(J .error)" = "Conflict" ] || fail "duplicate register is not Conflict"
echo "409 Conflict"

say "short password is 400"
STATUS=$(post /v1/register '{"email":"bob@example.com","password":"short","name":"Bob"}')
[ "$STATUS" = "400" ] || fail "short password answered $STATUS"
echo "400 Invalid"

say "bad password is 401 and leaves an event"
STATUS=$(post /v1/login '{"email":"alice@example.com","password":"wrong-pass","ip":"10.0.0.1","userAgent":"smoke"}')
[ "$STATUS" = "401" ] || fail "bad login answered $STATUS: $(cat "$BODY")"
[ "$(J .error)" = "Unauthorized" ] || fail "bad login is not Unauthorized"
echo "401 Unauthorized"

say "good login issues a token"
STATUS=$(post /v1/login '{"email":"alice@example.com","password":"correct-horse","ip":"10.0.0.1","userAgent":"smoke"}')
[ "$STATUS" = "200" ] || fail "login answered $STATUS: $(cat "$BODY")"
TOKEN=$(J .token)
SESSION_ID=$(J .sessionId)
[ -n "$TOKEN" ] || fail "login returned no token"
echo "session $SESSION_ID"

say "token verifies at the issuer"
VERIFIED=$(curl -sS -X POST "$ISSUER/v1/verify" -H 'content-type: application/json' -d "{\"token\":\"$TOKEN\"}")
[ "$(printf '%s' "$VERIFIED" | jq -r .valid)" = "true" ] || fail "issued session token is not valid"
[ "$(printf '%s' "$VERIFIED" | jq -r .userId)" = "$ALICE_ID" ] || fail "token carries another user"
echo "valid for alice"

say "one session is listed"
STATUS=$(get "/v1/users/$ALICE_ID/sessions")
[ "$STATUS" = "200" ] || fail "sessions answered $STATUS"
[ "$(J 'length')" = "1" ] || fail "expected one session, got $(J 'length')"
[ "$(J '.[0].id')" = "$SESSION_ID" ] || fail "session list has another id"
echo "1 session"

say "welcome letter is in Mailpit"
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  grep -q 'Welcome to IdentityVault' "$MAIL" && break
  sleep 0.5
done
grep -q 'Welcome to IdentityVault' "$MAIL" || fail "welcome letter was not delivered"
echo "welcome delivered"

say "reset request sends a token"
STATUS=$(post /v1/password/request '{"email":"alice@example.com"}')
[ "$STATUS" = "200" ] || fail "reset request answered $STATUS: $(cat "$BODY")"
[ "$(J .sent)" = "true" ] || fail "reset request did not report sent"
RESET_ID=""
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  RESET_ID=$(jq -r '[.messages[] | select(.Subject | contains("Reset your IdentityVault"))][0].ID // empty' "$MAIL")
  [ -n "$RESET_ID" ] && break
  sleep 0.5
done
[ -n "$RESET_ID" ] || fail "reset letter was not delivered"
mail_api "/api/v1/message/$RESET_ID" > "$MSG"
RESET_TOKEN=$(jq -r '.Text' "$MSG" | grep -Eo '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1)
[ -n "$RESET_TOKEN" ] || fail "reset letter carries no token"
echo "token delivered"

say "unknown address does not enumerate"
STATUS=$(post /v1/password/request '{"email":"nobody@example.com"}')
[ "$STATUS" = "200" ] || fail "unknown reset answered $STATUS"
[ "$(J .sent)" = "true" ] || fail "unknown reset differs from a known one"
[ "$(J .expiresAt)" = "0" ] || fail "unknown reset leaked an expiry"
echo "same shape"

say "confirm reset changes the password and revokes sessions"
STATUS=$(post /v1/password/confirm "{\"token\":\"$RESET_TOKEN\",\"newPassword\":\"new-horse-battery\"}")
[ "$STATUS" = "200" ] || fail "confirm answered $STATUS: $(cat "$BODY")"
[ "$(J .ok)" = "true" ] || fail "confirm did not report ok"
[ "$(J .sessionsRevoked)" = "1" ] || fail "expected one revoked session, got $(J .sessionsRevoked)"
STATUS=$(get "/v1/users/$ALICE_ID/sessions")
[ "$(J 'length')" = "0" ] || fail "a session survived the reset"
echo "password changed, session revoked"

say "a reset token is single use"
STATUS=$(post /v1/password/confirm "{\"token\":\"$RESET_TOKEN\",\"newPassword\":\"another-password\"}")
[ "$STATUS" = "409" ] || fail "reused token answered $STATUS"
echo "409 Conflict"

say "old password is refused, new one works"
STATUS=$(post /v1/login '{"email":"alice@example.com","password":"correct-horse","ip":"10.0.0.2","userAgent":"smoke"}')
[ "$STATUS" = "401" ] || fail "old password answered $STATUS"
STATUS=$(post /v1/login '{"email":"alice@example.com","password":"new-horse-battery","ip":"10.0.0.2","userAgent":"smoke"}')
[ "$STATUS" = "200" ] || fail "new password answered $STATUS: $(cat "$BODY")"
echo "only the new password"

say "risk consumer flags a leaked account"
STATUS=$(post /v1/register '{"email":"leak@example.com","password":"leaky-horse","name":"Leak"}')
[ "$STATUS" = "201" ] || fail "leak register answered $STATUS"
LEAK_ID=$(J .id)
for _ in 1 2 3; do
  STATUS=$(post /v1/login '{"email":"leak@example.com","password":"wrong-pass","ip":"203.0.113.9","userAgent":"smoke"}')
  [ "$STATUS" = "401" ] || fail "leak bad login answered $STATUS"
done
STATUS=$(post /v1/login '{"email":"leak@example.com","password":"leaky-horse","ip":"203.0.113.9","userAgent":"smoke"}')
[ "$STATUS" = "200" ] || fail "leak login answered $STATUS: $(cat "$BODY")"

RISK=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/users/$LEAK_ID/sessions")
  if [ "$STATUS" = "200" ] && [ "$(J 'length')" = "1" ]; then
    # The user row is what applyRisk updates; read it through the stats count.
    STATUS=$(get /v1/stats)
    if [ "$(J .highRisk)" -ge 1 ]; then RISK=1; break; fi
  fi
  sleep 0.5
done
[ -n "$RISK" ] || fail "risk consumer did not flag the account"
echo "high risk counted"

say "security alert is in Mailpit"
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=100' > "$MAIL"
  grep -q 'Security alert for leak@example.com' "$MAIL" && break
  sleep 0.5
done
grep -q 'Security alert for leak@example.com' "$MAIL" || fail "security alert was not delivered"
echo "alert delivered"

say "hash chain advanced in Redis"
CHAIN=$(docker compose -f "$COMPOSE" exec -T queue redis-cli GET msg:risk:chain:last | tr -d '\r')
[ -n "$CHAIN" ] || fail "risk chain is empty"
echo "$CHAIN" | grep -Eq '[0-9a-f]{64}' || fail "risk chain is not a sha256 link"
echo "chain link written"

say "no dead letters"
DEAD=$(docker compose -f "$COMPOSE" exec -T queue sh -c 'for k in $(redis-cli --scan --pattern "arcod:q:*:dead"); do echo "$k"; done' | tr -d '\r')
[ -z "$DEAD" ] || fail "dead letters: $DEAD"
echo "none"

say "stats"
STATUS=$(get /v1/stats)
[ "$STATUS" = "200" ] || fail "stats answered $STATUS"
[ "$(J .users)" = "2" ] || fail "expected two users, got $(J .users)"
[ "$(J .logins)" -ge 3 ] || fail "login counter did not move"
[ "$(J .failures)" -ge 4 ] || fail "failure counter did not move"
[ "$(J .highRisk)" = "1" ] || fail "expected one high-risk account"
echo "$(cat "$BODY")"

say "logout revokes the session"
STATUS=$(post /v1/login '{"email":"alice@example.com","password":"new-horse-battery","ip":"10.0.0.3","userAgent":"smoke"}')
[ "$STATUS" = "200" ] || fail "login before logout answered $STATUS"
SESSION_ID=$(J .sessionId)
STATUS=$(post /v1/logout "{\"sessionId\":\"$SESSION_ID\"}")
[ "$STATUS" = "200" ] || fail "logout answered $STATUS"
[ "$(J .revoked)" = "true" ] || fail "logout did not revoke"
STATUS=$(get "/v1/users/$ALICE_ID/sessions")
[ "$STATUS" = "200" ] || fail "sessions after logout answered $STATUS"
jq -e --arg id "$SESSION_ID" 'all(.[]; .id != $id)' "$BODY" >/dev/null || fail "logout left the session"
echo "revoked"

printf "\nPASS: 071-identity-vault\n"
