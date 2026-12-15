#!/usr/bin/env bash
# 016-api-gateway: Keycloak operators, Redis kv (API keys and per-minute
# quotas), a Redis queue of access events, a Node gateway that relays any
# method/path to an external upstream, and a Node consumer that writes the
# access log to ClickHouse. Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8100}"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-016-body.json

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" -f compose.override.yml logs --tail 150 >&2 || true; fi
  docker compose -f "$COMPOSE" -f compose.override.yml down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

token() {
  docker compose -f "$COMPOSE" -f compose.override.yml exec -T service node -e "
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

req() { curl -sS -o "$BODY" -w "%{http_code}" "$@"; }

say "build and start"
arcod_run build --impl >/dev/null
docker compose -f "$COMPOSE" -f compose.override.yml up -d --wait
OPS=$(token ops)

say "ping and anonymous refusal"
[ "$(req "$BASE/v1/ping")" = 200 ] || fail "ping"
[ "$(req -X POST "$BASE/v1/keys" -H 'content-type: application/json' -d '{"tenant":"acme","quotaPerMinute":2}')" = 401 ] || fail "anonymous issue must be 401"

say "issue key and call upstream twice"
[ "$(req -X POST "$BASE/v1/keys" -H "authorization: Bearer $OPS" -H 'content-type: application/json' -d '{"tenant":"acme","quotaPerMinute":2}')" = 201 ] || fail "issue key"
KEY=$(J .key)
[ -n "$KEY" ] && [ "$KEY" != null ] || fail "no key in answer"
[ "$(req "$BASE/gateway/v1/echo?q=one" -H "x-api-key: $KEY")" = 200 ] || fail "GET proxy"
[ "$(J .query.q)" = one ] || fail "query not forwarded"
[ "$(J .tenant)" = acme ] || fail "tenant header not forwarded"
[ "$(req -X POST "$BASE/gateway/v1/echo" -H "x-api-key: $KEY" -H 'content-type: application/json' -d '{"payload":"hello"}')" = 200 ] || fail "POST proxy"
[ "$(J .echo)" = hello ] || fail "payload not forwarded"

say "quota stops the third call"
[ "$(req "$BASE/gateway/v1/echo?q=three" -H "x-api-key: $KEY")" = 429 ] || fail "quota must be 429"

say "access log reaches ClickHouse"
for i in $(seq 1 20); do
  [ "$(req "$BASE/v1/access?tenant=acme" -H "authorization: Bearer $OPS")" = 200 ] || { sleep 0.5; continue; }
  N=$(J 'length')
  [ "${N:-0}" -ge 2 ] && break
  sleep 0.5
done
[ "$(J 'length')" -ge 2 ] || fail "access log rows missing"
[ "$(J '.[0].status')" = 200 ] || fail "access log status"

say "revoked key is refused"
[ "$(req -X DELETE "$BASE/v1/keys/$KEY" -H "authorization: Bearer $OPS")" = 200 ] || fail "revoke"
[ "$(req "$BASE/gateway/v1/echo" -H "x-api-key: $KEY")" = 401 ] || fail "revoked key must be 401"

say "PASS"
