#!/usr/bin/env bash
# End-to-end: mysql + redis queue + s3 + mailpit on the compose network.
# Template -> campaign -> fan-out consumer -> deliver consumer -> stats, CSV
# export to S3, idempotent second fan-out; then mailpit is stopped and the
# delivery spends its retry budget into the dead letter.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8094}"
BASE="http://localhost:${PORT}"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"
RUN_PID=""

fail() { echo "FAIL: $*" >&2; exit 1; }
say() { echo "- $*"; }

# Mailpit is a compose service. Its HTTP API is not published to the host, so
# every read runs inside the container; the image ships wget for its own
# healthcheck, and the list/detail shapes below are Mailpit's own API.
mailpit() {
  docker compose -f .arcod/build/docker-compose.yml exec -T mailpit \
    wget -qO- "http://127.0.0.1:8025$1"
}
mail_total() { mailpit /api/v1/messages | jq -r .total; }
mail_details() {
  local id
  for id in $(mailpit /api/v1/messages | jq -r '.messages[].ID'); do
    mailpit "/api/v1/message/$id"
    echo
  done
}

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else "$ARCOD" "$@"; fi
}

cleanup() {
  if [ -n "$RUN_PID" ]; then
    kill "$RUN_PID" >/dev/null 2>&1 || true
    wait "$RUN_PID" 2>/dev/null || true
  fi
  docker compose -f .arcod/build/docker-compose.yml down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker compose -f .arcod/build/docker-compose.yml down -v >/dev/null 2>&1 || true

arcod_run check >/dev/null
arcod_run build --impl --port "$PORT" >/dev/null
arcod_run run --impl --port "$PORT" >/tmp/arcod-sample-036.log 2>&1 &
RUN_PID=$!

for _ in $(seq 1 180); do
  if curl -fsS "$BASE/healthz" >/dev/null 2>&1; then break; fi
  sleep 1
done
curl -fsS "$BASE/healthz" >/dev/null || fail "service did not become healthy (see /tmp/arcod-sample-036.log)"
say "health: ok (service + mysql + redis queue + s3)"

# A healthy service already implies a healthy mailpit: compose starts the
# service only after the mailbox healthcheck passes.
mailpit /livez >/dev/null || fail "mailpit is not up"
say "mail: mailpit is up (SMTP 1025, inbox API 8025)"

# 1. Template, then the same code again: Conflict, not a second row.
CODE=$(curl -s -o /tmp/arcod-036-template.json -w '%{http_code}' -X POST "$BASE/v1/templates" \
  -H 'content-type: application/json' \
  -d '{"code":"launch","name":"Launch","subject":"Hello {{name}}","body":"Hi {{name}}, {{campaign}} starts now"}')
[ "$CODE" = "201" ] || fail "template create answered $CODE"
DUP=$(curl -s -o /tmp/arcod-036-dup.json -w '%{http_code}' -X POST "$BASE/v1/templates" \
  -H 'content-type: application/json' \
  -d '{"code":"launch","name":"Launch","subject":"x","body":"y"}')
[ "$DUP" = "409" ] || fail "duplicate template code answered $DUP, want 409"
say "template: created, duplicate code: 409"

# 2. Campaign: four accepted addresses.
CODE=$(curl -s -o /tmp/arcod-036-campaign.json -w '%{http_code}' -X POST "$BASE/v1/campaigns" \
  -H 'content-type: application/json' \
  -d '{"templateCode":"launch","name":"Spring launch","audience":[{"email":"alice@arcod.test","name":"Alice"},{"email":"bob@arcod.test","name":"Bob"},{"email":"carol@arcod.test","name":"Carol"},{"email":"dana@arcod.test","name":"Dana"}]}')
[ "$CODE" = "201" ] || fail "campaign create answered $CODE"
CID=$(jq -r .id /tmp/arcod-036-campaign.json)
[ "$CID" != "null" ] || fail "campaign has no id"
say "campaign: ${CID:0:8} accepted, fan-out is the consumer's job"

# 3. The consumers finish on their own: no tick, no admin call.
STATUS=""
for _ in $(seq 1 90); do
  VIEW=$(curl -fsS "$BASE/v1/campaigns/$CID")
  STATUS=$(echo "$VIEW" | jq -r .campaign.status)
  if [ "$STATUS" = "done" ]; then break; fi
  sleep 1
done
[ "$STATUS" = "done" ] || fail "campaign stuck in $STATUS"
echo "$VIEW" | jq -e '.total == 4 and .sent == 4 and .failed == 0 and .queued == 0' >/dev/null \
  || fail "counts are wrong: $(echo "$VIEW" | jq -c '{total,sent,failed,queued}')"
say "deliveries: 4 rows, 4 sent, 0 failed, 0 queued (consumer-driven)"

# 4. The mailbox holds exactly the four messages, personalised. Mailpit's list
# is a summary; the body lives on the per-message endpoint, so both are read.
[ "$(mail_total)" = "4" ] || fail "mailpit has $(mail_total) messages, want 4"
DETAILS=$(mail_details)
echo "$DETAILS" | jq -s -e '[.[] | select(.Text | contains("Spring launch starts now"))] | length == 4' >/dev/null \
  || fail "the campaign name was not rendered into every body"
echo "$DETAILS" | jq -s -e '[.[] | select(any(.To[]; .Address == "alice@arcod.test") and (.Text | contains("Hi Alice")))] | length == 1' >/dev/null \
  || fail "alice's message is not personalised"
say "mail: 4 personalised messages in mailpit"

# 5. Analytics: the day row and the CSV in S3.
DAILY=$(curl -fsS "$BASE/v1/daily")
echo "$DAILY" | jq -e '.sent == 4 and .failed == 0' >/dev/null || fail "daily stats are $(echo "$DAILY" | jq -c '{sent,failed}')"
say "analytics: day row sent=4 failed=0"

REPORT=$(curl -fsS "$BASE/v1/campaigns/$CID/report")
[ "$(echo "$REPORT" | jq -r .rows)" = "4" ] || fail "report rows are $(echo "$REPORT" | jq -r .rows)"
[ "$(echo "$REPORT" | jq -r .key)" = "reports/$CID.csv" ] || fail "unexpected report key"
CSV=$(curl -fsS "$BASE/v1/campaigns/$CID/report.csv" | jq -r .body)
[ "$(echo "$CSV" | wc -l | tr -d ' ')" = "5" ] || fail "csv has $(echo "$CSV" | wc -l | tr -d ' ') lines, want 5"
echo "$CSV" | head -1 | grep -q '^email,name,status,attempts,error,sent_at$' || fail "csv header is wrong"
echo "$CSV" | grep -q 'dana@arcod.test,Dana,sent,1,' || fail "csv lost dana's delivery"
say "export: 4 rows in s3, csv readable back through the service"

# 6. A second fan-out for the same campaign changes nothing.
BEFORE=$(mail_total)
curl -fsS -X POST "$BASE/v1/admin/fanout/$CID" >/dev/null
sleep 3
AFTER=$(mail_total)
[ "$BEFORE" = "$AFTER" ] || fail "a repeated fan-out mailed again: $BEFORE -> $AFTER"
[ "$(curl -fsS "$BASE/v1/campaigns/$CID/deliveries" | jq -r .total)" = "4" ] || fail "a repeated fan-out duplicated rows"
say "idempotency: repeated fan-out, still 4 deliveries and 4 messages"

# 7. The transport itself fails: with mailpit stopped the deliver consumer
# spends three attempts on one message, marks the row failed and the runtime
# moves it to the dead letter.
docker compose -f .arcod/build/docker-compose.yml stop mailpit >/dev/null
DOWN=$(curl -s -o /tmp/arcod-036-down.json -w '%{http_code}' -X POST "$BASE/v1/campaigns" \
  -H 'content-type: application/json' \
  -d '{"templateCode":"launch","name":"Down","audience":[{"email":"erin@arcod.test","name":"Erin"}]}')
[ "$DOWN" = "201" ] || fail "campaign while mailpit is down answered $DOWN"
DOWN_ID=$(jq -r .id /tmp/arcod-036-down.json)
for _ in $(seq 1 60); do
  FAILED_ID=$(curl -fsS "$BASE/v1/campaigns/$DOWN_ID/deliveries" | jq -r '.items[] | select(.status == "failed") | .id')
  [ -n "$FAILED_ID" ] && break
  sleep 1
done
[ -n "$FAILED_ID" ] || fail "delivery never failed while the transport was down"
for _ in $(seq 1 30); do
  DEAD=$(curl -fsS "$BASE/v1/dead")
  [ "$(echo "$DEAD" | jq -r .total)" = "1" ] && break
  sleep 0.25
done
[ "$(echo "$DEAD" | jq -r .total)" = "1" ] || fail "dead letter has $(echo "$DEAD" | jq -r .total) messages, want 1"
echo "$DEAD" | jq -e --arg id "$FAILED_ID" '.ids | index($id)' >/dev/null \
  || fail "dead letter does not carry the failed delivery id"
DAILY=$(curl -fsS "$BASE/v1/daily")
echo "$DAILY" | jq -e '.sent == 4 and .failed == 1' >/dev/null || fail "daily stats are $(echo "$DAILY" | jq -c '{sent,failed}')"
say "transport down: failed delivery ${FAILED_ID:0:8} in the dead letter, day row sent=4 failed=1"

# 8. Negative paths stay explicit.
BAD=$(curl -s -o /tmp/arcod-036-bad.json -w '%{http_code}' -X POST "$BASE/v1/campaigns" \
  -H 'content-type: application/json' \
  -d '{"templateCode":"launch","name":"Empty","audience":[]}')
[ "$BAD" = "400" ] || fail "empty audience answered $BAD, want 400"
MISSING=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/v1/campaigns/00000000-0000-0000-0000-000000000000")
[ "$MISSING" = "404" ] || fail "unknown campaign answered $MISSING, want 404"
say "errors: empty audience 400, unknown campaign 404"

echo "PASS: notification center (mysql + redis queue + s3 + mailpit)"
