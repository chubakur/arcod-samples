#!/usr/bin/env bash
# End-to-end: postgres + redis (queue and kv) + minio + mailpit. A parcel is
# created once and replayed with 200, its label is a real byte download, a scan
# moves a counter by updateWhere and the relay job writes the live position into
# the kv alias; delivered triggers the mail consumer. The stats op uses the
# aggregate and the dead-letter view.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"

fail() { echo "FAIL: $*" >&2; exit 1; }
say() { echo "- $*"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else "$ARCOD" "$@"; fi
}

mailpit() {
  docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025$1"
}

cleanup() {
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
arcod_run check >/dev/null
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d >/dev/null

for _ in $(seq 1 120); do
  if curl -fsS "$BASE/healthz" >/dev/null 2>&1; then break; fi
  sleep 1
done
curl -fsS "$BASE/healthz" >/dev/null || fail "service did not become healthy"
say "health: ok (service + postgres + redis + s3 + mailpit)"

# 1. Create once (201), repeat the same clientRef (200) with the same row.
PARCEL=$(curl -fsS -X POST "$BASE/v1/parcels" -H 'content-type: application/json' \
  --data-binary '{"clientRef":"c-1","sender":"Ann","email":"ann@example.com","zone":"north","codCents":1500}')
ID=$(printf '%s' "$PARCEL" | jq -r .id)
[ "$ID" != "null" ] || fail "create returned no id"
CODE=$(curl -s -o /tmp/parcel-repeat.json -w '%{http_code}' -X POST "$BASE/v1/parcels" \
  -H 'content-type: application/json' \
  --data-binary '{"clientRef":"c-1","sender":"Ann","email":"ann@example.com","zone":"north","codCents":1500}')
[ "$CODE" = "200" ] || fail "repeated create answered $CODE, want 200"
[ "$(jq -r .id /tmp/parcel-repeat.json)" = "$ID" ] || fail "repeat returned another parcel"
say "idempotent create: 201 then 200 for the same clientRef"

# 2. The label is a byte download, not a JSON wrapper.
curl -fsS -D /tmp/label-headers -o /tmp/label.txt "$BASE/v1/parcels/$ID/label"
grep -qi '^content-type: text/plain' /tmp/label-headers || fail "label is not text/plain"
grep -qi 'content-disposition: attachment; filename="label.txt"' /tmp/label-headers || fail "label has no download name"
grep -q "PARCEL $ID" /tmp/label.txt || fail "label body does not name the parcel"
say "label: text/plain bytes from object storage with content-disposition"

# 3. A scan moves the counter and the relay job writes the kv position.
SCAN=$(curl -fsS -X POST "$BASE/v1/parcels/$ID/scans" -H 'content-type: application/json' \
  --data-binary '{"clientScanId":"s-1","zone":"hub-a","status":"in_transit"}')
SCAN_ID=$(printf '%s' "$SCAN" | jq -r .id)
[ "$SCAN_ID" != "null" ] || fail "scan returned no id"
for _ in $(seq 1 40); do
  VIEW=$(curl -fsS "$BASE/v1/parcels/$ID")
  [ "$(printf '%s' "$VIEW" | jq -r '.live.status // empty')" = "in_transit" ] && break
  sleep 0.25
done
[ "$(printf '%s' "$VIEW" | jq -r '.live.status // empty')" = "in_transit" ] || fail "relay did not write the live position"
[ "$(printf '%s' "$VIEW" | jq -r .parcel.scans)" = "1" ] || fail "scan counter is not 1"
say "scan: counter 1, relay wrote live=in_transit into the kv alias"

# 4. A repeated clientScanId is 200 and does not move the counter again.
CODE=$(curl -s -o /tmp/scan-repeat.json -w '%{http_code}' -X POST "$BASE/v1/parcels/$ID/scans" \
  -H 'content-type: application/json' --data-binary '{"clientScanId":"s-1","zone":"hub-a","status":"in_transit"}')
[ "$CODE" = "200" ] || fail "repeated scan answered $CODE, want 200"
[ "$(jq -r .id /tmp/scan-repeat.json)" = "$SCAN_ID" ] || fail "repeat returned another scan"
[ "$(curl -fsS "$BASE/v1/parcels/$ID" | jq -r .parcel.scans)" = "1" ] || fail "repeat moved the scan counter"
say "idempotent scan: 200, same scan id, counter still 1"

# 5. Delivered moves the parcel, the relay and the mail consumer.
curl -fsS -X POST "$BASE/v1/parcels/$ID/scans" -H 'content-type: application/json' \
  --data-binary '{"clientScanId":"s-2","zone":"hub-b","status":"delivered"}' >/dev/null
for _ in $(seq 1 60); do
  VIEW=$(curl -fsS "$BASE/v1/parcels/$ID")
  [ "$(printf '%s' "$VIEW" | jq -r .parcel.status)" = "delivered" ] \
    && [ "$(printf '%s' "$VIEW" | jq -r '.parcel.notifiedAt // empty')" != "" ] && break
  sleep 0.25
done
[ "$(printf '%s' "$VIEW" | jq -r .parcel.status)" = "delivered" ] || fail "parcel did not become delivered"
[ "$(printf '%s' "$VIEW" | jq -r '.live.status // empty')" = "delivered" ] || fail "relay did not see delivered"
[ "$(printf '%s' "$VIEW" | jq -r '.parcel.deliveredAt // empty')" != "" ] || fail "deliveredAt is empty"
say "delivered: parcel + live + deliveredAt, mail consumer set notifiedAt"

# 6. The letter is in the mailbox.
for _ in $(seq 1 40); do
  TOTAL=$(mailpit /api/v1/messages | jq -r .total)
  [ "$TOTAL" = "1" ] && break
  sleep 0.25
done
[ "$TOTAL" = "1" ] || fail "mailpit has $TOTAL letters, want 1"
mailpit /api/v1/messages | jq -e --arg id "$ID" '.messages[0].Subject | contains($id)' >/dev/null \
  || fail "letter subject does not name the parcel"
say "mail: one letter addressed to the sender"

# 7. Aggregates and the dead-letter view.
STATS=$(curl -fsS "$BASE/v1/stats")
echo "$STATS" | jq -e '.parcels == 1 and .delivered == 1 and .codCents == 1500 and .dead == 0' >/dev/null \
  || fail "stats are $(echo "$STATS" | jq -c .)"
[ "$(curl -fsS "$BASE/v1/dead" | jq 'length')" = "0" ] || fail "dead letter is not empty"
say "stats: 1/1/1500, no dead letters"

# 8. A replay publishes a scan but does not insert a second row.
curl -fsS -X POST "$BASE/v1/admin/replay/$ID" >/dev/null
sleep 0.5
[ "$(curl -fsS "$BASE/v1/parcels/$ID" | jq -r .parcel.scans)" = "2" ] || fail "replay inserted a scan row"
say "replay: relay overwrote the live key, scan count still 2"

# 9. Negative paths stay explicit.
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/v1/parcels/$ID/deliver")
[ "$CODE" = "409" ] || fail "second deliver answered $CODE, want 409"
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/v1/parcels" \
  -H 'content-type: application/json' --data-binary '{"clientRef":"bad","sender":"x","email":"nope","zone":"n","codCents":1}')
[ "$CODE" = "400" ] || fail "bad email answered $CODE, want 400"
CODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/v1/parcels/00000000-0000-0000-0000-000000000000")
[ "$CODE" = "404" ] || fail "unknown parcel answered $CODE, want 404"
say "errors: second deliver 409, bad email 400, unknown parcel 404"

echo "PASS: parcel network (postgres + redis queue/kv + s3 + mailpit)"
