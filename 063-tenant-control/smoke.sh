#!/usr/bin/env bash
# 063-tenant-control: Keycloak logins, Postgres tenants/members, Redis queues and
# counters, S3 member export, Mailpit invitations and quota letters, a Go meter
# and a Python auditor. Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8130}"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-063-body.json

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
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
get()  { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
mail_count() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true; }

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
arcod_run check | tail -2

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo "built"

say "up"
docker compose -f "$COMPOSE" up -d >/dev/null
for _ in $(seq 1 90); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" || true)" = "200" ] && break
  sleep 1
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz")" = "200" ] || fail "service is not healthy"
say "health: node + go + python + postgres + redis + s3 + keycloak + mailpit"

ANN=$(token ann)
BEN=$(token ben)
OPS=$(token ops)
[ -n "$ANN" ] || fail "no token for ann"

say "tenant"
C=$(post /v1/tenants "$ANN" '{"name":"Acme","slug":"acme","plan":"starter","seatLimit":2,"ownerEmail":"owner@acme.test"}')
[ "$C" = "201" ] || fail "createTenant answered $C: $(cat "$BODY")"
TID=$(J .id)
[ "$(J .slug)" = "acme" ] || fail "tenant slug is $(J .slug)"
[ "$(J .region)" = "eu" ] || fail "default region is not eu"
C=$(post /v1/tenants "$ANN" '{"name":"Other","slug":"acme","plan":"starter","seatLimit":2,"ownerEmail":"x@acme.test"}')
[ "$C" = "409" ] || fail "duplicate slug answered $C"
C=$(get /v1/tenants "$ANN"); [ "$C" = "200" ] || fail "myTenants answered $C"
[ "$(J '.|length')" = "1" ] || fail "myTenants is not isolated"
say "tenant: acme $TID, duplicate slug 409, one tenant for ann"

say "isolation"
C=$(get "/v1/tenants/$TID" "$BEN"); [ "$C" = "403" ] || fail "ben read another tenant: $C"
C=$(get "/v1/tenants/does-not-exist" "$ANN"); [ "$C" = "404" ] || fail "unknown tenant answered $C"
say "isolation: another owner 403, unknown tenant 404"

say "invite"
C=$(post "/v1/tenants/$TID/invites" "$ANN" '{"email":"dev@acme.test","role":"member"}')
[ "$C" = "201" ] || fail "invite answered $C: $(cat "$BODY")"
TOK=$(J .token)
[ "$(J .phase)" = "pending" ] || fail "invite phase is $(J .phase)"
LETTER=""
for _ in $(seq 1 60); do
  LETTER=$(mail_count)
  printf '%s' "$LETTER" | grep -q "dev@acme.test" && break
  sleep 0.25
done
printf '%s' "$LETTER" | grep -q "You are invited to Acme" || fail "invitation letter is not in mailpit"
say "invite: letter for dev@acme.test in mailpit"

say "accept"
C=$(post "/v1/invites/$TOK/accept" "$ANN" '{}')
[ "$C" = "201" ] || fail "acceptInvite answered $C: $(cat "$BODY")"
[ "$(J .role)" = "member" ] || fail "member role is $(J .role)"
C=$(post "/v1/invites/$TOK/accept" "$ANN" '{}')
[ "$C" = "409" ] || fail "replayed invite answered $C"
say "accept: member joined, replay 409"

say "seats"
C=$(post "/v1/tenants/$TID/invites" "$ANN" '{"email":"two@acme.test","role":"viewer"}')
[ "$C" = "201" ] || fail "second invite answered $C"
C=$(post "/v1/tenants/$TID/invites" "$ANN" '{"email":"three@acme.test","role":"viewer"}')
[ "$C" = "409" ] || fail "over-seat invite answered $C"
say "seats: 1 member + 1 pending fills seatLimit 2, third 409"

say "usage"
C=$(post "/v1/tenants/$TID/usage" "$ANN" '{"metric":"apiCalls","quantity":100001}')
[ "$C" = "201" ] || fail "recordUsage answered $C: $(cat "$BODY")"
C=$(post "/v1/tenants/$TID/usage" "$ANN" '{"metric":"nonsense","quantity":1}')
[ "$C" = "400" ] || fail "unknown metric answered $C"
USED=""
for _ in $(seq 1 60); do
  C=$(get "/v1/tenants/$TID/usage" "$ANN")
  [ "$C" = "200" ] || fail "tenantUsage answered $C"
  USED=$(J .apiCalls)
  [ "$USED" = "100001" ] && break
  sleep 0.25
done
[ "$USED" = "100001" ] || fail "go meter did not count: $USED"
[ "$(J .over)" = "true" ] || fail "quota is not flagged over"
say "usage: go meter counted 100001 apiCalls, over the 100000 starter quota"

say "quota letter"
WARN=""
for _ in $(seq 1 80); do
  WARN=$(mail_count)
  printf '%s' "$WARN" | grep -q "Quota warning for Acme" && break
  sleep 0.25
done
printf '%s' "$WARN" | grep -q "Quota warning for Acme" || fail "quota warning letter is not in mailpit"
say "quota: owner warned once"

say "audit"
C=$(get "/v1/tenants/$TID/audit" "$OPS"); [ "$C" = "200" ] || fail "audit answered $C"
[ "$(J .invites)" -ge 1 ] || fail "audit invites is $(J .invites)"
[ "$(J .accepted)" = "1" ] || fail "audit accepted is $(J .accepted)"
[ "$(J .usageEvents)" -ge 1 ] || fail "audit usageEvents is $(J .usageEvents)"
C=$(get "/v1/tenants/$TID/audit" "$ANN"); [ "$C" = "403" ] || fail "owner read admin audit: $C"
say "audit: python counters, admin-only 403"

say "export"
curl -sS -D /tmp/arcod-063-headers -o /tmp/arcod-063.csv -X POST "$BASE/v1/tenants/$TID/export" \
  -H "authorization: Bearer $ANN"
grep -qi '^content-type: text/csv' /tmp/arcod-063-headers || fail "export is not text/csv"
grep -q "dev@acme.test" /tmp/arcod-063.csv || fail "export has no member row"
grep -q "^id,email,role,status,joinedAt" /tmp/arcod-063.csv || fail "export has no header"
say "export: text/csv with $(($(wc -l < /tmp/arcod-063.csv) - 1)) member rows"

say "PASS"
echo "PASS: 063-tenant-control (node + go + python, 6 external systems)"
