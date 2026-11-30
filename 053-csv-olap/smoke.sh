#!/usr/bin/env bash
# End-to-end: mysql + redis queue + s3 + clickhouse. A CSV lands in S3, the
# consumer appends every valid line to ClickHouse, the typed select aggregates
# by region, the export writes the aggregate back to S3, and a second ingest
# proves that DISTINCT keeps the order count honest under at-least-once.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8095}"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"

fail() { echo "FAIL: $*" >&2; exit 1; }
say() { echo "- $*"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else "$ARCOD" "$@"; fi
}

cleanup() {
  code=$?
  # The stack is the only witness to a consumer that died before it could write
  # a status: tear it down silently and the failure says "stuck in queued" and
  # nothing else. Print the logs first, only when the run is already failing.
  if [ "$code" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 120 >&2 || true
  fi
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
say "health: ok (service + mysql + redis + s3 + clickhouse)"

# The compiler writes the ClickHouse DDL to .arcod/build/clickhouse/schema.sql,
# but it only applies it when CLICKHOUSE_URL is set in the build's environment —
# and the build runs on the host, before the container has an address. A volume
# that survived an earlier run hides this: the table is already there. A fresh
# volume does not, and the consumer dies with "Table default.OrderEvent does
# not exist" (CI run 46373122679). So the stack gets its schema here, once.
docker compose -f "$COMPOSE" exec -T clickhouse \
  clickhouse-client --user arcod --password arcod --multiquery \
  < .arcod/build/clickhouse/schema.sql || fail "clickhouse schema was not applied"
say "clickhouse: OrderEvent created from .arcod/build/clickhouse/schema.sql"

# 1. One CSV with four data lines: three valid, one truncated.
CSV='order_id,region,amount,at
a-1,eu,1200,2026-11-20T10:00:00Z
a-2,us,2500,2026-11-20T11:00:00Z
a-3,eu,800,2026-11-21T09:30:00Z
broken,eu,42'
UPLOAD=$(curl -fsS -X POST "$BASE/v1/uploads" -H 'content-type: application/json' \
  --data-binary "$(jq -Rn --arg body "$CSV" '{name:"november.csv",body:$body}')")
ID=$(printf '%s' "$UPLOAD" | jq -r .id)
[ "$ID" != "null" ] || fail "upload has no id"
[ "$(printf '%s' "$UPLOAD" | jq -r .status)" = "queued" ] || fail "upload is not queued"
say "upload: $ID queued, CSV in S3"

# 2. The consumer runs on its own.
for _ in $(seq 1 60); do
  ROW=$(curl -fsS "$BASE/v1/uploads/$ID")
  [ "$(printf '%s' "$ROW" | jq -r .status)" = "done" ] && break
  sleep 0.5
done
[ "$(printf '%s' "$ROW" | jq -r .status)" = "done" ] || fail "upload stuck in $(printf '%s' "$ROW" | jq -r .status)"
[ "$(printf '%s' "$ROW" | jq -r .lines)" = "3" ] || fail "lines are $(printf '%s' "$ROW" | jq -r .lines), want 3"
[ "$(printf '%s' "$ROW" | jq -r .failed)" = "1" ] || fail "failed is $(printf '%s' "$ROW" | jq -r .failed), want 1"
say "consumer: 3 rows appended to ClickHouse, 1 bad line counted"

# 3. The typed select aggregates by region.
REPORT=$(curl -fsS "$BASE/v1/uploads/$ID/report")
echo "$REPORT" | jq -e '.regions == 2 and .orders == 3 and .revenue == 4500' >/dev/null \
  || fail "report is $(echo "$REPORT" | jq -c '{regions,orders,revenue}')"
echo "$REPORT" | jq -e '.rows[0] == {"region":"eu","orders":2,"revenue":2000}' >/dev/null \
  || fail "eu row is $(echo "$REPORT" | jq -c '.rows[0]')"
echo "$REPORT" | jq -e '.rows[1].region == "us" and .rows[1].revenue == 2500' >/dev/null \
  || fail "us row is $(echo "$REPORT" | jq -c '.rows[1]')"
say "clickhouse: eu 2/2000, us 1/2500"

# 4. The aggregate becomes a CSV in S3, readable back through the service.
EXPORT=$(curl -fsS -X POST "$BASE/v1/uploads/$ID/export")
[ "$(printf '%s' "$EXPORT" | jq -r .key)" = "reports/$ID.csv" ] || fail "unexpected export key"
[ "$(printf '%s' "$EXPORT" | jq -r .rows)" = "2" ] || fail "export rows are $(printf '%s' "$EXPORT" | jq -r .rows)"
FILE=$(curl -fsS "$BASE/v1/uploads/$ID/export.csv")
printf '%s' "$FILE" | jq -r .body | head -1 | grep -q '^region,orders,revenue$' || fail "export header is wrong"
printf '%s' "$FILE" | jq -r .body | grep -q '^eu,2,2000$' || fail "export lost the eu row"
say "export: reports/$ID.csv in S3, read back through the service"

# 5. Re-publish the same CSV: append is at-least-once, DISTINCT keeps orders.
curl -fsS -X POST "$BASE/v1/admin/reingest/$ID" >/dev/null
for _ in $(seq 1 60); do
  [ "$(curl -fsS "$BASE/v1/uploads/$ID" | jq -r .status)" = "done" ] && break
  sleep 0.5
done
AGAIN=$(curl -fsS "$BASE/v1/uploads/$ID/report")
[ "$(printf '%s' "$AGAIN" | jq -r .orders)" = "3" ] || fail "a repeated ingest changed orders to $(printf '%s' "$AGAIN" | jq -r .orders)"
say "at-least-once: rows appended twice, DISTINCT orders still 3"

# 6. Negative paths stay explicit.
CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/v1/uploads" \
  -H 'content-type: application/json' -d '{"name":"","body":"x"}')
[ "$CODE" = "400" ] || fail "empty name answered $CODE, want 400"
CODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/v1/uploads/00000000-0000-0000-0000-000000000000")
[ "$CODE" = "404" ] || fail "unknown upload answered $CODE, want 404"
say "errors: empty name 400, unknown upload 404"

echo "PASS: sales warehouse (mysql + redis queue + s3 + clickhouse)"
