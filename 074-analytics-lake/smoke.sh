#!/usr/bin/env bash
# 074-analytics-lake: Postgres tenants/batches/reports, Redis dedupe + queue,
# MinIO raw/clean/digest/report objects, ClickHouse rows, Mailpit letters.
# Node gate + Go normalizer + Python digest.
#
# The smoke sends one SDK batch with a duplicate and a malformed event, proves
# the raw archive is deduplicated, waits for the Go normalizer to leave a clean
# batch, reads the numbers back from ClickHouse, asks for a CSV report, and
# checks the Python digest and the letter. Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT="${PORT:-8098}"
NORMALIZER_PORT="$((PORT + 1))"
DIGEST_PORT="$((PORT + 2))"
BASE="http://localhost:$PORT"
NORMALIZER_BASE="http://localhost:$NORMALIZER_PORT"
DIGEST_BASE="http://localhost:$DIGEST_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-074-body.json
MAIL=/tmp/arcod-074-mail.json

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }
arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}
post() { curl -sS -o "$BODY" -w "%{http_code}" -X POST "$BASE$1" -H "content-type: application/json" -d "$2"; }
get() { curl -sS -o "$BODY" -w "%{http_code}" "$BASE$1"; }
mail_api() { docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"; }

cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 250 >&2 || true; fi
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
for url in "$BASE/healthz" "$NORMALIZER_BASE/healthz" "$DIGEST_BASE/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url is not healthy"
done
echo "health: node + go + python + postgres + redis + clickhouse + s3 + mailpit"

say "a tenant and its key"
STATUS=$(post /v1/tenants '{"name":"Acme Shop","contactEmail":"ops@acme.test","plan":"pro"}')
[ "$STATUS" = "201" ] || fail "createTenant answered $STATUS: $(cat "$BODY")"
TENANT=$(J .id)
API_KEY=$(J .apiKey)
[ -n "$API_KEY" ] || fail "tenant has no api key"
echo "tenant $TENANT key ${API_KEY:0:8}..."

say "collect: 4 accepted, 1 duplicate, 1 malformed"
EVENTS='{"apiKey":"'"$API_KEY"'","events":[
 {"eventId":"e1","name":" Page_View ","actorId":"u1","url":"https://shop.example.com/pricing?ref=ad","userAgent":"Mozilla/5.0","occurredAt":"2026-12-04T09:00:00Z","value":0},
 {"eventId":"e2","name":"page_view","actorId":"u2","url":"https://www.shop.example.com/","userAgent":"Googlebot/2.1","occurredAt":"2026-12-04T09:01:00Z","value":0},
 {"eventId":"e3","name":"signup","actorId":"u3","url":"https://shop.example.com/signup","userAgent":"Mozilla/5.0","occurredAt":"2026-12-04T09:02:00Z","value":0},
 {"eventId":"e4","name":"purchase","actorId":"u1","url":"https://shop.example.com/checkout","userAgent":"Mozilla/5.0","occurredAt":"2026-12-04T09:03:00Z","value":249.5},
 {"eventId":"e1","name":"page_view","actorId":"u1","url":"https://shop.example.com/pricing","userAgent":"Mozilla/5.0","occurredAt":"2026-12-04T09:04:00Z","value":0},
 {"eventId":"","name":"broken","actorId":"u9","url":"https://shop.example.com/","userAgent":"Mozilla/5.0","occurredAt":"2026-12-04T09:05:00Z","value":0}
]}'
STATUS=$(post /v1/collect "$EVENTS")
[ "$STATUS" = "202" ] || fail "collect answered $STATUS: $(cat "$BODY")"
BATCH=$(J .batchId)
[ "$(J .accepted)" = "4" ] || fail "collect accepted $(J .accepted), expected 4"
[ "$(J .duplicates)" = "1" ] || fail "collect duplicates $(J .duplicates), expected 1"
[ "$(J .queued)" = "true" ] || fail "collect did not queue"
echo "batch $BATCH: 4 accepted, 1 duplicate"

say "a second flush of the same id is deduplicated across batches"
STATUS=$(post /v1/collect '{"apiKey":"'"$API_KEY"'","events":[{"eventId":"e1","name":"page_view","actorId":"u1","url":"https://shop.example.com/","userAgent":"Mozilla/5.0","occurredAt":"2026-12-04T10:00:00Z","value":0}]}')
[ "$STATUS" = "202" ] || fail "duplicate-only collect answered $STATUS: $(cat "$BODY")"
[ "$(J .accepted)" = "0" ] || fail "duplicate-only collect accepted $(J .accepted)"
[ "$(J .duplicates)" = "1" ] || fail "duplicate-only collect duplicates $(J .duplicates)"
[ "$(J .queued)" = "false" ] || fail "duplicate-only collect queued a batch"
echo "no second batch, one duplicate"

say "Go normalizer leaves a clean batch and the loader fills ClickHouse"
PHASE=""
for _ in $(seq 1 90); do
  STATUS=$(get "/v1/batches/$BATCH")
  PHASE=$(J .phase)
  [ "$PHASE" = "loaded" ] && break
  sleep 1
done
[ "$PHASE" = "loaded" ] || fail "batch is '$PHASE', expected loaded: $(cat "$BODY")"
CLEAN_KEY=$(J .cleanKey)
[ "$CLEAN_KEY" = "clean/$BATCH.ndjson" ] || fail "clean key is $CLEAN_KEY"
[ "$(J .accepted)" = "4" ] || fail "batch accepted is $(J .accepted)"
[ "$(J .rejected)" = "1" ] || fail "batch rejected is $(J .rejected)"
echo "loaded: clean/$BATCH.ndjson, 4 accepted, 1 rejected"

say "overview is read from ClickHouse"
STATUS=$(get "/v1/overview/$TENANT")
[ "$STATUS" = "200" ] || fail "overview answered $STATUS: $(cat "$BODY")"
[ "$(J .events)" = "4" ] || fail "overview events is $(J .events)"
[ "$(J .actors)" = "3" ] || fail "overview actors is $(J .actors)"
[ "$(J .bots)" = "1" ] || fail "overview bots is $(J .bots)"
[ "$(J '.top | length')" = "3" ] || fail "overview top has $(J '.top | length') rows"
PAGE_VIEWS=$(J '.top[] | select(.name == "page_view") | .events')
[ "$PAGE_VIEWS" = "2" ] || fail "page_view count is $PAGE_VIEWS"
echo "overview: 4 events, 3 actors, 1 bot, top 3"

say "report job aggregates the range into a CSV"
STATUS=$(post /v1/reports '{"apiKey":"'"$API_KEY"'","fromAt":"2020-01-01T00:00:00Z","toAt":"2030-01-01T00:00:00Z"}')
[ "$STATUS" = "202" ] || fail "requestReport answered $STATUS: $(cat "$BODY")"
REPORT=$(J .id)
PHASE=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/reports/$REPORT")
  PHASE=$(J .report.phase)
  [ "$PHASE" = "done" ] && break
  sleep 1
done
[ "$PHASE" = "done" ] || fail "report is '$PHASE', expected done: $(cat "$BODY")"
[ "$(J .report.events)" = "4" ] || fail "report events is $(J .report.events)"
[ "$(J .report.actors)" = "3" ] || fail "report actors is $(J .report.actors)"
[ "$(J .report.bots)" = "1" ] || fail "report bots is $(J .report.bots)"
[ "$(J .report.reportKey)" = "reports/$REPORT.csv" ] || fail "report key is wrong"
[ "$(J '.rows | length')" = "3" ] || fail "report rows is $(J '.rows | length')"
PURCHASE_ACTORS=$(J '.rows[] | select(.name == "purchase") | .actors')
[ "$PURCHASE_ACTORS" = "1" ] || fail "purchase actors is $PURCHASE_ACTORS"
echo "report done: 4 events, 3 actors, CSV in S3"

say "Python digest reads the raw archive"
DIGESTS=""
for _ in $(seq 1 60); do
  STATUS=$(get "/v1/digests/$TENANT")
  DIGESTS=$(J '. | length')
  [ "$DIGESTS" = "1" ] && break
  sleep 1
done
[ "$STATUS" = "200" ] || fail "digests answered $STATUS: $(cat "$BODY")"
[ "$DIGESTS" = "1" ] || fail "digests has $DIGESTS rows, expected 1"
[ "$(J '.[0].events')" = "4" ] || fail "digest events is $(J '.[0].events')"
[ "$(J '.[0].actors')" = "3" ] || fail "digest actors is $(J '.[0].actors')"
[ "$(J '.[0].bots')" = "1" ] || fail "digest bots is $(J '.[0].bots')"
[ "$(J '.[0].topEvent')" = "page_view" ] || fail "digest top event is $(J '.[0].topEvent')"
DIGEST_KEY=$(J '.[0].key')
[ "$DIGEST_KEY" = "digest/$TENANT/$BATCH.json" ] || fail "digest key is $DIGEST_KEY"
echo "digest: 4 events, 3 actors, top page_view"

say "Mailpit has the report letter"
FOUND=""
for _ in $(seq 1 40); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  FOUND=$(jq -r '[.messages[] | select(.Subject | startswith("Report ready"))] | length' "$MAIL")
  [ "$FOUND" -ge 1 ] && break
  sleep 0.5
done
[ "$FOUND" -ge 1 ] || fail "report letter is missing"
echo "letter: Report ready"

say "bad input and 404s"
STATUS=$(post /v1/collect '{"apiKey":"'"$API_KEY"'","events":[]}')
[ "$STATUS" = "400" ] || fail "empty collect answered $STATUS"
STATUS=$(post /v1/collect '{"apiKey":"ak_wrong","events":[{"eventId":"x","name":"x","actorId":"u","url":"https://x.test/","userAgent":"ua","occurredAt":"2026-12-04T09:00:00Z","value":0}]}')
[ "$STATUS" = "404" ] || fail "unknown key answered $STATUS"
[ "$(J .error)" = "NotFound" ] || fail "unknown key did not name NotFound"
STATUS=$(get "/v1/batches/00000000-0000-0000-0000-000000000000")
[ "$STATUS" = "404" ] || fail "missing batch answered $STATUS"
STATUS=$(get "/v1/overview/00000000-0000-0000-0000-000000000000")
[ "$STATUS" = "404" ] || fail "missing tenant overview answered $STATUS"
STATUS=$(get "/v1/reports/00000000-0000-0000-0000-000000000000")
[ "$STATUS" = "404" ] || fail "missing report answered $STATUS"
STATUS=$(post /v1/reports '{"apiKey":"'"$API_KEY"'","fromAt":"2030-01-01T00:00:00Z","toAt":"2020-01-01T00:00:00Z"}')
[ "$STATUS" = "400" ] || fail "reversed range answered $STATUS"
echo "400 empty/invalid, 404 unknown key/batch/tenant/report"

printf "\nPASS 074-analytics-lake\n"
