#!/usr/bin/env bash
# 068-code-forge: Keycloak users, Postgres repositories/commits/pulls, S3
# commit objects and patches, Redis queues and counters, Mailpit letters, a
# host CI hook. Node API + Go diff engine + Python review policy.
#
# The smoke pushes two branches, opens a leaky pull (blocked by the Python
# policy), opens a clean one (passes and merges), downloads the Go-written
# patch, reads the CI hook receipts and the counters, and ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8092}"
PACKER_PORT="$((PORT + 1))"
REVIEWER_PORT="$((PORT + 2))"
MOCK_PORT="$((PORT + 3))"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-068-body.json
MOCK_JS="/tmp/arcod-068-mock-$$.cjs"
MOCK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 250 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK_JS"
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
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
wait_phase() {
  for _ in $(seq 1 80); do
    get "/v1/pulls/$1" "$2" >/dev/null || true
    P=$(J .phase 2>/dev/null || true)
    [ "$P" = "$3" ] && return 0
    sleep 0.5
  done
  return 1
}

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo "built"

# The CI provider: the first call fails with 503 on purpose, so the retry in
# the queue job is the thing under test. Every later call is accepted.
cat > "$MOCK_JS" <<'MOCK_JS'
const http = require('http');
let hits = 0;
let accepted = 0;
let last = { event: '', prId: '', repoId: '' };
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    const reply = (code, value) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(value));
    };
    if (req.url === '/healthz') return reply(200, { ok: true });
    if (req.url === '/hits') return reply(200, { hits, accepted, ...last });
    if (req.url !== '/hooks/forge' || req.method !== 'POST') return reply(404, { error: 'not found' });
    hits += 1;
    if (hits === 1) return reply(503, { error: 'ci busy' });
    try { last = JSON.parse(body || '{}'); } catch (error) { last = {}; }
    accepted += 1;
    reply(200, { ok: true, receipt: 'ci-' + accepted });
  });
});
server.listen(Number(process.env.MOCK_PORT || 8095), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-068-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "http://localhost:$MOCK_PORT/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "http://localhost:$MOCK_PORT/healthz" >/dev/null || fail "ci hook mock did not start"

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
for url in "$BASE/healthz" "http://localhost:$PACKER_PORT/healthz" "http://localhost:$REVIEWER_PORT/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url is not healthy"
done
echo "health: node + go + python + postgres + redis + s3 + keycloak + mailpit + ci hook"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "repository"
C=$(post /v1/repos none '{"name":"Payments","slug":"payments","ownerEmail":"ann@example.com"}')
[ "$C" = "401" ] || fail "anonymous createRepo answered $C"
C=$(post /v1/repos "$ANN" '{"name":"Payments","slug":"Pay ments","ownerEmail":"ann@example.com"}')
[ "$C" = "400" ] || fail "an invalid slug answered $C"
C=$(post /v1/repos "$ANN" '{"name":"Payments","slug":"payments","ownerEmail":"ann@example.com"}')
[ "$C" = "201" ] || fail "createRepo answered $C: $(cat "$BODY")"
REPO=$(J .id)
C=$(post /v1/repos "$ANN" '{"name":"Payments again","slug":"payments","ownerEmail":"ann@example.com"}')
[ "$C" = "409" ] || fail "duplicate slug answered $C"
say "repo: $REPO, duplicate slug 409"

say "commits"
C=$(post "/v1/repos/$REPO/commits" "$BEN" '{"branch":"main","message":"x","files":[{"path":"a.txt","content":"x"}]}')
[ "$C" = "403" ] || fail "another user pushed: $C"
C=$(post "/v1/repos/$REPO/commits" "$ANN" '{"branch":"main","message":"bad path","files":[{"path":"../etc/passwd","content":"x"}]}')
[ "$C" = "400" ] || fail "a traversal path answered $C"
C=$(post "/v1/repos/$REPO/commits" "$ANN" '{"branch":"main","message":"base","files":[{"path":"README.md","content":"# Payments\n\nA small service.\n"},{"path":"app.js","content":"const express = require(\"express\");\nconst app = express();\napp.get(\"/healthz\", (req, res) => res.json({ ok: true }));\napp.listen(3000);\n"}]}')
[ "$C" = "201" ] || fail "first push answered $C: $(cat "$BODY")"
BASE_COMMIT=$(J .id)
[ "$(J .files)" = "2" ] || fail "the first commit has $(J .files) files"
C=$(post "/v1/repos/$REPO/commits" "$ANN" '{"branch":"feature","message":"add config","files":[{"path":"app.js","content":"const express = require(\"express\");\nconst app = express();\napp.get(\"/healthz\", (req, res) => res.json({ ok: true }));\napp.get(\"/config\", (req, res) => res.json({ region: \"eu\" }));\napp.listen(3001);\n"},{"path":"config.env","content":"AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE\nDB_PASSWORD=hunter2\n# TODO rotate before release\n"}]}')
[ "$C" = "201" ] || fail "feature push answered $C: $(cat "$BODY")"
say "commits: base $BASE_COMMIT, feature head $(J .id)"

say "pull with a leak"
C=$(post "/v1/repos/$REPO/pulls" "$ANN" '{"title":"Config","sourceBranch":"nope","targetBranch":"main"}')
[ "$C" = "400" ] || fail "an unknown source branch answered $C"
C=$(post "/v1/repos/$REPO/pulls" "$ANN" '{"title":"Config","sourceBranch":"feature","targetBranch":"main"}')
[ "$C" = "202" ] || fail "openPull answered $C: $(cat "$BODY")"
PR1=$(J .id)
[ "$(J .phase)" = "diffing" ] || fail "a new pull is $(J .phase)"
wait_phase "$PR1" "$ANN" blocked || fail "pull stayed $(J .phase): $(J .notes)"
[ "$(J .verdict)" = "blocked" ] || fail "verdict is $(J .verdict)"
ADD=$(J .additions)
DEL=$(J .deletions)
[ "$ADD" -ge 1 ] && [ "$DEL" -ge 1 ] || fail "diff numbers +$ADD -$DEL"
[ "$(J .filesChanged)" = "2" ] || fail "filesChanged is $(J .filesChanged)"
printf '%s' "$(J .notes)" | grep -q "aws-key" || fail "notes do not name the key: $(J .notes)"
[ "$(J .riskScore)" -ge 80 ] || fail "risk score is $(J .riskScore)"
say "review: blocked, +$ADD -$DEL in 2 files, risk $(J .riskScore)"

say "blocked merge and patch"
C=$(post "/v1/pulls/$PR1/merge" "$ANN" '{}')
[ "$C" = "409" ] || fail "merging a blocked pull answered $C"
C=$(curl -sS -o /tmp/arcod-068-patch.diff -w "%{http_code}" "$BASE/v1/pulls/$PR1/patch" -H "authorization: Bearer $ANN")
[ "$C" = "200" ] || fail "patch answered $C"
grep -q "diff --git a/app.js b/app.js" /tmp/arcod-068-patch.diff || fail "no app.js hunk in the patch"
grep -q "diff --git a/config.env b/config.env" /tmp/arcod-068-patch.diff || fail "no config.env hunk in the patch"
grep -q "^+AWS_ACCESS_KEY_ID=AKIAIOSFODNN7EXAMPLE" /tmp/arcod-068-patch.diff || fail "the added secret is not in the patch"
C=$(get "/v1/pulls/$PR1/patch" "$BEN")
[ "$C" = "403" ] || fail "another user read the patch: $C"
say "patch: Go-written object, served by Node, secret line present"

say "clean pull and merge"
C=$(post "/v1/repos/$REPO/commits" "$ANN" '{"branch":"docs","message":"document the config","files":[{"path":"README.md","content":"# Payments\n\nA small service.\n\nSet REGION in config.env.\n"}]}')
[ "$C" = "201" ] || fail "docs push answered $C"
C=$(post "/v1/repos/$REPO/pulls" "$ANN" '{"title":"Docs","sourceBranch":"docs","targetBranch":"main"}')
[ "$C" = "202" ] || fail "second openPull answered $C"
PR2=$(J .id)
wait_phase "$PR2" "$ANN" reviewed || fail "second pull stayed $(J .phase): $(J .notes)"
[ "$(J .verdict)" = "pass" ] || fail "second verdict is $(J .verdict): $(J .notes)"
C=$(post "/v1/pulls/$PR2/merge" "$ANN" '{}')
[ "$C" = "200" ] || fail "merge answered $C: $(cat "$BODY")"
[ "$(J .phase)" = "merged" ] || fail "pull is $(J .phase) after merge"
C=$(post "/v1/pulls/$PR2/merge" "$ANN" '{}')
[ "$C" = "409" ] || fail "a second merge answered $C"
say "merge: $PR2 merged, repeat 409"

say "ci hook"
HOOK=""
for _ in $(seq 1 60); do
  HOOK=$(curl -sS "http://localhost:$MOCK_PORT/hits" || true)
  printf '%s' "$HOOK" | grep -q '"accepted":1' && break
  sleep 0.5
done
printf '%s' "$HOOK" | grep -q '"hits":2' || fail "ci hook was called: $HOOK"
printf '%s' "$HOOK" | grep -q '"event":"pull_request.merged"' || fail "ci hook event: $HOOK"
printf '%s' "$HOOK" | grep -q "$PR2" || fail "ci hook did not carry $PR2: $HOOK"
say "ci: first 503 retried, second accepted with $PR2"

say "mail"
LETTERS=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true)
printf '%s' "$LETTERS" | grep -q "Review blocked: #1 Config" || fail "no blocked letter"
printf '%s' "$LETTERS" | grep -q "Review pass: #2 Docs" || fail "no pass letter"
say "mail: blocked and pass letters in Mailpit"

say "counters"
REVIEWS=$(docker compose -f "$COMPOSE" exec -T queue redis-cli GET "forge:reviews" 2>/dev/null | tr -d "\n")
BLOCKED=$(docker compose -f "$COMPOSE" exec -T queue redis-cli GET "forge:blocked" 2>/dev/null | tr -d "\n")
[ "$REVIEWS" = "2" ] || fail "forge:reviews is '$REVIEWS'"
[ "$BLOCKED" = "1" ] || fail "forge:blocked is '$BLOCKED'"
say "counters: reviews 2, blocked 1 (Python wrote raw keys)"

say "object store"
KEYS=$(docker compose -f "$COMPOSE" exec -T s3 wget -qO- "http://127.0.0.1:9000/files?list-type=2&prefix=objects/commits/" 2>/dev/null || true)
printf '%s' "$KEYS" | grep -q "manifest.json" || fail "no commit manifest in the object store"
PATCHES=$(docker compose -f "$COMPOSE" exec -T s3 wget -qO- "http://127.0.0.1:9000/files?list-type=2&prefix=objects/patches/" 2>/dev/null || true)
printf '%s' "$PATCHES" | grep -q "$PR1.diff" || fail "no patch object for $PR1"
printf '%s' "$PATCHES" | grep -q "$PR2.diff" || fail "no patch object for $PR2"
say "objects: manifests and two patches in the bucket"

say "stats"
C=$(get "/v1/repos/$REPO/stats" "$ANN")
[ "$C" = "200" ] || fail "stats answered $C"
[ "$(J .commits)" = "3" ] || fail "commits is $(J .commits)"
[ "$(J .pulls)" = "2" ] || fail "pulls is $(J .pulls)"
[ "$(J .merged)" = "1" ] || fail "merged is $(J .merged)"
[ "$(J .blocked)" = "1" ] || fail "blocked is $(J .blocked)"
[ "$(J .open)" = "0" ] || fail "open is $(J .open)"
C=$(get "/v1/repos/$REPO/pulls" "$ANN")
[ "$C" = "200" ] || fail "pulls answered $C"
[ "$(jq 'length' "$BODY")" = "2" ] || fail "pulls list has $(jq 'length' "$BODY") rows"
say "stats: 3 commits, 2 pulls, 1 merged, 1 blocked"

say "PASS"
echo "PASS: 068-code-forge (node + go + python, 6 external systems)"
