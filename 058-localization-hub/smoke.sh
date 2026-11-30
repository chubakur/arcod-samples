#!/usr/bin/env bash
# 058-localization-hub: Keycloak sign-in, Postgres projects/strings, Redis
# queue + kv, MinIO imports and bundles, Mailpit letters. A Go consumer splits
# an imported CSV, a Python service scores every translation, a Node consumer
# writes the published JSON bundle to S3 and mails the owner. Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
SEG_PORT="$((PORT + 1))"
QUAL_PORT="$((PORT + 2))"
BASE="http://localhost:$PORT"
SEG="http://localhost:$SEG_PORT"
QUAL="http://localhost:$QUAL_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-058-body.json

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else "$ARCOD" "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 160 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

# Keycloak publishes no port: tokens are minted inside the compose network, by
# the service container, the way a real client would.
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

postc() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -H "authorization: Bearer ${2:-none}" -d "$3"; }
getc() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }
getj() { getc "$1" "${2:-}" >/dev/null; cat "$BODY"; }

docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W050 on Go bodies is the known mixed-language warning)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d >/dev/null

for _ in $(seq 1 150); do curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BASE/healthz" >/dev/null || fail "node service did not become healthy"
for _ in $(seq 1 90); do curl -fsS "$SEG/v1/segmenter/ping" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$SEG/v1/segmenter/ping" | jq -e ".ok == true" >/dev/null || fail "go segmenter ping failed"
for _ in $(seq 1 60); do curl -fsS "$QUAL/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$QUAL/healthz" >/dev/null || fail "python quality service is not healthy"
say "health: node + go + python + keycloak + postgres + redis + s3 + mailpit"

say "identity: anonymous 401, tokens for ann, ben and cat"
[ "$(postc /v1/projects "" '{"name":"x","ownerEmail":"x@y.z","sourceLocale":"en","targetLocale":"de","glossary":[]}')" = "401" ] || fail "anonymous create must be 401"
ANN=$(token ann); BEN=$(token ben); CAT=$(token cat)
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$CAT" ] || fail "token minting failed"
[ "$(getc /v1/projects "$ANN")" = "200" ] || fail "myProjects must answer 200"
[ "$(J length)" = "0" ] || fail "ann must start with no projects"

say "project: created by ann, ben joins, cat stays outside"
PROJ_BODY=$(jq -n --arg name "Storefront" --arg email "ann@example.com" \
  --argjson glossary '["cart=Warenkorb","checkout=Kasse"]' \
  '{name:$name,ownerEmail:$email,sourceLocale:"en",targetLocale:"de",glossary:$glossary}')
[ "$(postc /v1/projects "$ANN" "$PROJ_BODY")" = "201" ] || fail "ann project must be 201: $(cat "$BODY")"
PROJECT=$(J .id)
[ "$(J .targetLocale)" = "de" ] || fail "target locale is $(J .targetLocale)"
[ "$(J '.glossary | length')" = "2" ] || fail "glossary must hold two pairs"
[ "$(getj /v1/projects "$ANN" | jq length)" = "1" ] || fail "ann must see one project"
[ "$(getj /v1/projects "$BEN" | jq length)" = "0" ] || fail "ben must see none before joining"
[ "$(postc "/v1/projects/$PROJECT/join" "$BEN" '{}')" = "201" ] || fail "ben join must be 201"
MEMBER=$(J .id)
[ "$(J .role)" = "translator" ] || fail "joined role is $(J .role)"
[ "$(postc "/v1/projects/$PROJECT/join" "$BEN" '{}')" = "200" ] || fail "second join must be 200"
[ "$(J .id)" = "$MEMBER" ] || fail "second join must return the same membership"
[ "$(getj /v1/projects "$BEN" | jq length)" = "1" ] || fail "ben must see the joined project"
[ "$(getc "/v1/projects/$PROJECT/messages" "$CAT")" = "403" ] || fail "cat must not read a foreign catalogue"

say "import: owner only, CSV archived in S3, Go splits it"
CSV=$'key,source\ncart.title,Your cart\ncart.checkout,Proceed to checkout\norder.paid,Order {id} paid'
[ "$(postc "/v1/projects/$PROJECT/imports" "$BEN" "$(jq -n --arg csv "$CSV" '{key:"ben-1",csv:$csv}')")" = "403" ] || fail "translator import must be 403"
IMP_BODY=$(jq -n --arg csv "$CSV" '{key:"import-1",csv:$csv}')
[ "$(postc "/v1/projects/$PROJECT/imports" "$ANN" "$IMP_BODY")" = "201" ] || fail "owner import must be 201: $(cat "$BODY")"
IMPORT=$(J .id)
[ "$(J .s3Key)" = "imports/$PROJECT/$IMPORT.csv" ] || fail "import s3 key is $(J .s3Key)"
for _ in $(seq 1 120); do
  getc "/v1/projects/$PROJECT/imports" "$ANN" >/dev/null
  [ "$(J '.[0].status')" = "done" ] && break
  sleep 0.25
done
[ "$(J '.[0].status')" = "done" ] || fail "import stuck in $(J '.[0].status')"
[ "$(J '.[0].rows')" = "3" ] || fail "go splitter reported $(J '.[0].rows') rows"
[ "$(J '.[0].words')" = "8" ] || fail "go splitter reported $(J '.[0].words') words"

for _ in $(seq 1 60); do
  getc "/v1/projects/$PROJECT/messages" "$BEN" >/dev/null
  [ "$(J length)" = "3" ] && break
  sleep 0.25
done
[ "$(J length)" = "3" ] || fail "catalogue must hold 3 strings, got $(J length)"
[ "$(J '[.[] | select(.status == "new")] | length')" = "3" ] || fail "fresh strings must be new"
[ "$(J '[.[] | select(.msgKey == "cart.checkout")][0].words')" = "3" ] || fail "cart.checkout word count is wrong"
[ "$(J '[.[] | select(.msgKey == "order.paid")][0].sourceText')" = "Order {id} paid" ] || fail "placeholder source is wrong"

say "replay: the second import inserts no duplicate rows"
IMP2_BODY=$(jq -n --arg csv "$CSV" '{key:"import-2",csv:$csv}')
[ "$(postc "/v1/projects/$PROJECT/imports" "$ANN" "$IMP2_BODY")" = "201" ] || fail "second import must be 201"
IMPORT2=$(J .id)
for _ in $(seq 1 120); do
  getc "/v1/projects/$PROJECT/imports" "$ANN" >/dev/null
  [ "$(J ".[] | select(.id == \"$IMPORT2\") | .status")" = "done" ] && break
  sleep 0.25
done
sleep 1
[ "$(getj "/v1/projects/$PROJECT/messages" "$BEN" | jq length)" = "3" ] || fail "import replay duplicated strings"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .words)" = "8" ] || fail "replay changed the word total"

say "quality gate: Python scores placeholders and glossary pairs"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.title/translation" "$CAT" '{"text":"Ihr Warenkorb"}')" = "403" ] || fail "non-member submit must be 403"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.title/translation" "$BEN" '{"text":"Ihr Warenkorb"}')" = "201" ] || fail "ben submit must be 201"
[ "$(J .status)" = "auto_ok" ] || fail "cart.title must be auto_ok, got $(J .status)"
[ "$(J .score)" = "100" ] || fail "cart.title score is $(J .score)"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.checkout/translation" "$BEN" '{"text":"Weiter zur Zahlung"}')" = "201" ] || fail "bad checkout submit must be 201"
[ "$(J .status)" = "needs_review" ] || fail "missing glossary must need review, got $(J .status)"
[ "$(J .score)" = "70" ] || fail "glossary miss score is $(J .score)"
[ "$(J '.issues | join(" | ")')" = "glossary term missing: Kasse" ] || fail "glossary issue is $(J '.issues')"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.checkout/approve" "$ANN" '{}')" = "409" ] || fail "needs_review must not be approved"
[ "$(postc "/v1/projects/$PROJECT/messages/order.paid/translation" "$BEN" '{"text":"Bestellung bezahlt"}')" = "201" ] || fail "placeholder-missing submit must be 201"
[ "$(J .score)" = "60" ] || fail "missing placeholder score is $(J .score)"
[ "$(J '.issues | join(" | ")')" = "missing placeholder {id}" ] || fail "placeholder issue is $(J '.issues')"

say "review: reject sends it back, owner approves the corrected rows"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.title/reject" "$ANN" '{"reason":"prefer a full phrase"}')" = "200" ] || fail "reject must be 200"
[ "$(J .status)" = "rejected" ] || fail "rejected status is $(J .status)"
[ "$(J '.issues | join(" | ")')" = "rejected: prefer a full phrase" ] || fail "reject reason missing"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.title/translation" "$BEN" '{"text":"Ihr Warenkorb"}')" = "201" ] || fail "resubmit must be 201"
[ "$(J .status)" = "auto_ok" ] || fail "resubmit must pass the gate"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.title/approve" "$BEN" '{}')" = "403" ] || fail "translator approve must be 403"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.title/approve" "$ANN" '{}')" = "200" ] || fail "owner approve must be 200"
[ "$(J .status)" = "approved" ] || fail "cart.title is not approved"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.checkout/translation" "$BEN" '{"text":"Weiter zur Kasse"}')" = "201" ] || fail "fixed checkout must be 201"
[ "$(J .status)" = "auto_ok" ] || fail "fixed checkout must pass"
[ "$(postc "/v1/projects/$PROJECT/messages/cart.checkout/approve" "$ANN" '{}')" = "200" ] || fail "checkout approve must be 200"
[ "$(postc "/v1/projects/$PROJECT/messages/order.paid/translation" "$BEN" '{"text":"Bestellung {id} bezahlt"}')" = "201" ] || fail "fixed placeholder must be 201"
[ "$(J .status)" = "auto_ok" ] || fail "fixed placeholder must pass"
[ "$(postc "/v1/projects/$PROJECT/messages/order.paid/approve" "$ANN" '{}')" = "200" ] || fail "order.paid approve must be 200"

say "stats: 3 strings, 3 approved, 8 words, no bundles yet"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .total)" = "3" ] || fail "stats total is wrong"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .approved)" = "3" ] || fail "stats approved is wrong"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .needsReview)" = "0" ] || fail "stats needsReview is wrong"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .pending)" = "0" ] || fail "stats pending is wrong"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .words)" = "8" ] || fail "stats words is wrong"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .bundles)" = "0" ] || fail "stats bundles is wrong"

say "publish: owner only, consumer writes JSON to S3, owner gets a letter"
[ "$(postc "/v1/projects/$PROJECT/publish" "$BEN" '{}')" = "403" ] || fail "translator publish must be 403"
[ "$(postc "/v1/projects/$PROJECT/publish" "$ANN" '{}')" = "201" ] || fail "owner publish must be 201"
B1=$(J .id)
[ "$(J .version)" = "1" ] || fail "first bundle version is $(J .version)"
[ "$(J .status)" = "queued" ] || fail "new bundle must be queued"
for _ in $(seq 1 120); do
  code=$(curl -sS -o /tmp/arcod-058-b1.json -w "%{http_code}" "$BASE/v1/projects/$PROJECT/bundles/1")
  [ "$code" = "200" ] && break
  sleep 0.25
done
[ "$code" = "200" ] || fail "bundle v1 was not published"
jq -e '.version == 1 and .locale == "de" and .strings["cart.title"] == "Ihr Warenkorb" and .strings["cart.checkout"] == "Weiter zur Kasse" and .strings["order.paid"] == "Bestellung {id} bezahlt"' /tmp/arcod-058-b1.json >/dev/null || fail "bundle v1 content is wrong: $(cat /tmp/arcod-058-b1.json)"
curl -fsS -D /tmp/arcod-058-h1 -o /dev/null "$BASE/v1/projects/$PROJECT/bundles/1"
grep -qi "^content-type: application/json" /tmp/arcod-058-h1 || fail "bundle content-type is not application/json"
grep -qi 'filename="bundle.json"' /tmp/arcod-058-h1 || fail "bundle download name is missing"

say "mail: the buildBundle consumer mailed the owner"
for _ in $(seq 1 60); do
  MESSAGES=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=50" 2>/dev/null || true)
  printf "%s" "$MESSAGES" | grep -q "Bundle v1 for Storefront published" && break
  sleep 0.25
done
printf "%s" "$MESSAGES" | grep -q "Bundle v1 for Storefront published" || fail "bundle mail is missing"

say "second publish: version 2, same approved strings, idempotent content"
[ "$(postc "/v1/projects/$PROJECT/publish" "$ANN" '{}')" = "201" ] || fail "second publish must be 201"
[ "$(J .version)" = "2" ] || fail "second bundle version is $(J .version)"
for _ in $(seq 1 120); do
  code=$(curl -sS -o /tmp/arcod-058-b2.json -w "%{http_code}" "$BASE/v1/projects/$PROJECT/bundles/2")
  [ "$code" = "200" ] && break
  sleep 0.25
done
[ "$code" = "200" ] || fail "bundle v2 was not published"
[ "$(jq -c '.strings' /tmp/arcod-058-b1.json)" = "$(jq -c '.strings' /tmp/arcod-058-b2.json)" ] || fail "bundle v2 strings differ"
[ "$(getj "/v1/projects/$PROJECT/stats" "$ANN" | jq -r .bundles)" = "2" ] || fail "stats bundles must be 2"

say "404s and dead letters"
[ "$(curl -sS -o /dev/null -w "%{http_code}" "$BASE/v1/projects/$PROJECT/bundles/99")" = "404" ] || fail "unknown bundle must be 404"
[ "$(getc "/v1/projects/nope/stats" "$ANN")" = "404" ] || fail "unknown project must be 404"
[ "$(getj /v1/dead | jq length)" = "0" ] || fail "dead letters must be empty"

printf "\nPASS 058-localization-hub: 5 external systems (keycloak, postgres, redis, s3, mailpit), 3 runtimes (node, go, python), 3 consumers (%s)\n" "$BASE"
