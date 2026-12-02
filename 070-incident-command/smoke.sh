#!/usr/bin/env bash
# 070-incident-command: Node API (Keycloak, S3, ClickHouse, Mailpit, websocket,
# LLM, pager), Python ledger (the only Postgres writer) and the Go storm valve
# (Redis dedup). The smoke drives an alert storm, proves one incident per
# fingerprint, acks and resolves it, escalates an unacked one, seals evidence
# into a hash chain, drafts a postmortem and reads the analytics. Ends with PASS.
set -euo pipefail
# A silent exit is the worst failure mode: name the line and the command.
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT="${PORT:-8100}"
LEDGER_PORT="$((PORT + 1))"
EDGE_PORT="$((PORT + 2))"
BASE="http://localhost:$PORT"
COMPOSE=".arcod/build/docker-compose.yml"
BODY=/tmp/arcod-070-body.json
PAGER_PORT="${PAGER_PORT:-9098}"
LLM_PORT="${LLM_PORT:-9099}"
MOCK_PIDS=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "$BODY"; }

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  for pid in $MOCK_PIDS; do kill "$pid" >/dev/null 2>&1 || true; done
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

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
arcod check | tail -2

say "build"
arcod build --impl --port "$PORT" >/dev/null
echo built

say "mocks on :$PAGER_PORT (pager) and :$LLM_PORT (llm)"
pkill -f 'mock/pager.mjs' >/dev/null 2>&1 || true
pkill -f 'mock/llm.mjs' >/dev/null 2>&1 || true
node mock/pager.mjs >/tmp/arcod-070-pager.log 2>&1 & MOCK_PIDS="$MOCK_PIDS $!"
node mock/llm.mjs >/tmp/arcod-070-llm.log 2>&1 & MOCK_PIDS="$MOCK_PIDS $!"
for _ in $(seq 1 40); do
  if [ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$PAGER_PORT/healthz" 2>/dev/null || true)" = "200" ]; then break; fi
  sleep 0.25
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$PAGER_PORT/healthz" 2>/dev/null || true)" = "200" ] || fail "pager mock did not start"
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$LLM_PORT/healthz" 2>/dev/null || true)" = "200" ] || fail "llm mock did not start"

say "up"
docker compose -f "$COMPOSE" build >/dev/null
docker compose -f "$COMPOSE" up -d >/dev/null
for url in "$BASE/healthz" "http://localhost:$LEDGER_PORT/healthz" "http://localhost:$EDGE_PORT/healthz"; do
  READY=""
  for _ in $(seq 1 180); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" || true)" = "200" ]; then READY=1; break; fi
    sleep 1
  done
  [ -n "$READY" ] || fail "$url is not healthy"
done
echo "health: node + python + go + postgres + redis + s3 + clickhouse + keycloak + mailpit + pager + llm"

ANN=$(token ann)
BEN=$(token ben)
[ -n "$ANN" ] || fail "no token for ann"
[ -n "$BEN" ] || fail "no token for ben"

say "register a service"
C=$(post /v1/services none '{"name":"Payments","slug":"payments","tier":2,"team":"payments"}')
[ "$C" = "401" ] || fail "anonymous registerService answered $C"
C=$(post /v1/services "$ANN" '{"name":"Payments","slug":"payments","tier":2,"team":"payments"}')
[ "$C" = "201" ] || fail "registerService answered $C: $(cat "$BODY")"
SERVICE=$(J .service.id)
TOKEN=$(J .token)
[ -n "$TOKEN" ] || fail "no token in the reply"
[ "$(J .service.oncallEmail)" = "ann@example.com" ] || fail "on-call is $(J .service.oncallEmail)"
[ "$(jq -r '.service.tokenHash // "absent"' "$BODY")" = "absent" ] || fail "the token hash leaked to the client"
C=$(post /v1/services "$ANN" '{"name":"Payments","slug":"payments","tier":2,"team":"payments"}')
[ "$C" = "409" ] || fail "duplicate slug answered $C"
say "service: $SERVICE, token issued once, duplicate 409"

say "webhook: a bad token, an unknown service, a storm of four"
C=$(post_public /v1/alerts '{"serviceSlug":"payments","token":"wrong","rule":"api_latency","severity":"SEV2","source":"prom"}')
[ "$C" = "403" ] || fail "a forged token answered $C"
C=$(post_public /v1/alerts '{"serviceSlug":"ghost","token":"x","rule":"api_latency"}')
[ "$C" = "404" ] || fail "an unknown service answered $C"
C=$(post_public /v1/alerts '{"serviceSlug":"payments"}')
[ "$C" = "400" ] || fail "a body without a rule answered $C"
COUNT=0
for i in 1 2 3 4; do
  C=$(post_public /v1/alerts "{\"serviceSlug\":\"payments\",\"token\":\"$TOKEN\",\"rule\":\"api_latency\",\"severity\":\"SEV2\",\"source\":\"prom\",\"detail\":\"p99 over 2s ($i)\"}")
  [ "$C" = "202" ] || fail "alert $i answered $C: $(cat "$BODY")"
  COUNT=$((COUNT + 1))
done

say "one incident per fingerprint"
INC=""
for _ in $(seq 1 40); do
  get "/v1/services/$SERVICE/incidents" "$ANN" >/dev/null || true
  N=$(jq -r 'length' "$BODY" 2>/dev/null || echo 0)
  if [ "$N" = "1" ]; then INC=$(J '.[0].id'); break; fi
  sleep 0.5
done
[ -n "$INC" ] || fail "the storm opened $N incidents instead of one"
for _ in $(seq 1 40); do
  get "/v1/incidents/$INC" "$ANN" >/dev/null || true
  if [ "$(J .incident.alerts)" = "1" ]; then break; fi
  sleep 0.5
done
[ "$(J .incident.alerts)" = "1" ] || fail "four alerts of one fingerprint counted as $(J .incident.alerts) (the valve let one in three through)"
[ "$(J .incident.status)" = "open" ] || fail "a new incident is $(J .incident.status)"
say "incident: $INC, one row, alerts=1 after four"

say "ack: the first one wins"
C=$(post "/v1/incidents/$INC/ack" "$ANN" '{"note":"looking"}')
[ "$C" = "200" ] || fail "ack answered $C: $(cat "$BODY")"
ACKED=$(J .ackedAt)
WHO=$(J .commanderId)
[ "$(J .status)" = "acked" ] || fail "after ack the status is $(J .status)"
[ -n "$WHO" ] && [ "$WHO" != "null" ] || fail "the ack recorded no commander"
[ "$(J .commanderEmail)" = "ann@example.com" ] || fail "the ack recorded $(J .commanderEmail)"
sleep 1
C=$(post "/v1/incidents/$INC/ack" "$BEN" '{"note":"second"}')
[ "$C" = "200" ] || fail "the second ack answered $C"
[ "$(J .ackedAt)" = "$ACKED" ] || fail "the second ack moved ackedAt"
[ "$(J .commanderId)" = "$WHO" ] || fail "the second ack stole the incident: $(J .commanderId)"
say "ack: ben's late ack kept ann's clock"

say "websocket: a resolve is pushed to the desk"
docker compose -f "$COMPOSE" exec -T service node -e "
const ws = new WebSocket('ws://127.0.0.1:3000/ws?topic=incident:' + process.argv[1]);
const timer = setTimeout(() => { console.log('timeout'); process.exit(1); }, 12000);
ws.onmessage = (event) => {
  const msg = JSON.parse(event.data);
  if (msg.type === 'resolved') { console.log('pushed', msg.type, msg.mttrSeconds); clearTimeout(timer); ws.close(); process.exit(0); }
};
ws.onerror = () => { console.log('error'); process.exit(1); };
" "$INC" >/tmp/arcod-070-ws.log 2>&1 &
WS_PID=$!
sleep 1
C=$(post "/v1/incidents/$INC/resolve" "$ANN" '{"note":"rolled back"}')
[ "$C" = "200" ] || fail "resolve answered $C: $(cat "$BODY")"
[ "$(J .status)" = "resolved" ] || fail "after resolve the status is $(J .status)"
wait "$WS_PID" || fail "websocket did not deliver the resolve: $(cat /tmp/arcod-070-ws.log)"
say "resolve: pushed over websocket, mttr $(J .mttrSeconds)s"

say "escalation: an unacked incident gets louder"
C=$(post /v1/incidents "$ANN" "{\"serviceId\":\"$SERVICE\",\"title\":\"Checkout is down\",\"severity\":\"SEV1\"}")
[ "$C" = "201" ] || fail "openIncident answered $C: $(cat "$BODY")"
ESC=$(J .id)
for _ in $(seq 1 40); do
  PAGES=$(curl -s "http://localhost:$PAGER_PORT/pages" | jq -r '.pages | length' 2>/dev/null || echo 0)
  if [ "$PAGES" -ge 1 ]; then break; fi
  sleep 1
done
[ "$PAGES" -ge 1 ] || fail "the pager was never called"
curl -s "http://localhost:$PAGER_PORT/pages" | jq -e --arg id "$ESC" '.pages[] | select(.incidentId == $id)' >/dev/null \
  || fail "the pager was called for another incident"
for _ in $(seq 1 40); do
  LETTERS=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null || true)
  if printf '%s' "$LETTERS" | grep -q "unacked"; then break; fi
  sleep 1
done
printf '%s' "$LETTERS" | grep -q "unacked" || fail "no escalation letter at level 2"
get "/v1/incidents/$ESC" "$ANN" >/dev/null
LEVELS=$(jq -r '[.timeline[] | select(.kind == "escalated") | .text] | length' "$BODY")
[ "$LEVELS" -ge 2 ] || fail "only $LEVELS escalation entries"
say "escalation: paged, mailed, $LEVELS timeline entries"

say "evidence: two files, one chain"
C=$(post "/v1/incidents/$INC/evidence" "$ANN" '{"name":"api.log","body":"2026-12-02T10:00:00Z timeout calling payments-api"}')
[ "$C" = "201" ] || fail "uploadEvidence answered $C: $(cat "$BODY")"
EV1=$(J .id)
[ -z "$(J .sealedAt)" ] || fail "evidence is sealed before the job ran"
# The chain is linear per incident, so the first seal must exist before the
# second file is uploaded; otherwise both would chain on nothing.
for _ in $(seq 1 40); do
  get "/v1/incidents/$INC" "$ANN" >/dev/null
  FIRST=$(jq -r --arg id "$EV1" '.evidence[] | select(.id == $id) | .sealedAt' "$BODY")
  if [ -n "$FIRST" ] && [ "$FIRST" != "null" ]; then break; fi
  sleep 0.5
done
[ -n "$FIRST" ] && [ "$FIRST" != "null" ] || fail "the first seal never landed"
C=$(post "/v1/incidents/$INC/evidence" "$ANN" '{"name":"notes.md","body":"rolled back the release, latency back to 120ms"}')
[ "$C" = "201" ] || fail "second upload answered $C"
EV2=$(J .id)
for _ in $(seq 1 40); do
  get "/v1/incidents/$INC" "$ANN" >/dev/null
  SEALED=$(jq -r --arg id "$EV2" '.evidence[] | select(.id == $id) | .sealedAt' "$BODY")
  if [ -n "$SEALED" ]; then break; fi
  sleep 0.5
done
[ -n "$SEALED" ] && [ "$SEALED" != "null" ] || fail "the sealer did not run"
CHAIN1=$(jq -r --arg id "$EV1" '.evidence[] | select(.id == $id) | .chain' "$BODY")
CHAIN2=$(jq -r --arg id "$EV2" '.evidence[] | select(.id == $id) | .chain' "$BODY")
PREV2=$(jq -r --arg id "$EV2" '.evidence[] | select(.id == $id) | .prev' "$BODY")
[ -n "$CHAIN1" ] && [ "$CHAIN1" != "null" ] || fail "the first seal is empty"
[ "$PREV2" = "$CHAIN1" ] || fail "the second seal does not chain on the first"
[ "$CHAIN1" != "$CHAIN2" ] || fail "two files share one chain value"
C=$(get "/v1/evidence/$EV1/seal" "$ANN")
[ "$C" = "200" ] || fail "verifyEvidence answered $C"
[ "$(J .ok)" = "true" ] || fail "a clean object failed verification"
[ "$(J .fresh)" = "$(J .stored)" ] || fail "fresh and stored digests differ"
say "evidence: $EV1 sealed, $EV2 chained on it, verification ok"

say "postmortem: the model drafts, the letter leaves"
C=$(post "/v1/incidents/$INC/postmortem" "$ANN" '{}')
[ "$C" = "201" ] || fail "postmortem answered $C: $(cat "$BODY")"
KEY=$(J .key)
[ "$(J .model)" = "arcod-mock" ] || fail "the draft names model $(J .model)"
printf '%s' "$(J .draft)" | grep -q "What happened" || fail "the draft is empty"
docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages" 2>/dev/null | grep -q "Postmortem draft" \
  || fail "no postmortem letter"
say "postmortem: $KEY, model $(J .model), letter sent"

say "similar: neighbours are vectors, not labels"
SIM1=$(post /v1/incidents "$ANN" "{\"serviceId\":\"$SERVICE\",\"title\":\"Redis latency on checkout\",\"severity\":\"SEV2\"}" >/dev/null; J .id)
SIM2=$(post /v1/incidents "$ANN" "{\"serviceId\":\"$SERVICE\",\"title\":\"Redis latency on catalogue\",\"severity\":\"SEV3\"}" >/dev/null; J .id)
SIM3=$(post /v1/incidents "$ANN" "{\"serviceId\":\"$SERVICE\",\"title\":\"Disk full on builder\",\"severity\":\"SEV3\"}" >/dev/null; J .id)
C=$(get "/v1/incidents/$SIM1/similar" "$ANN")
[ "$C" = "200" ] || fail "similar answered $C: $(cat "$BODY")"
TOP=$(J '.[0].incidentId')
[ "$TOP" = "$SIM2" ] || fail "the nearest neighbour is $TOP, not the catalogue incident"
[ "$(jq -r '.[0].score > .[1].score' "$BODY")" = "true" ] || fail "scores are not ordered"
say "similar: $SIM1 nearest is $SIM2 (score $(J '.[0].score'))"

say "stats: incidents from Postgres, volume from ClickHouse"
C=$(get "/v1/services/$SERVICE/stats" "$ANN")
[ "$C" = "200" ] || fail "stats answered $C: $(cat "$BODY")"
[ "$(J .alerts)" = "2" ] || fail "ClickHouse counted $(J .alerts) alerts, expected the two the valve let through"
[ "$(J .opened)" -ge 5 ] || fail "the ledger counted $(J .opened) incidents"
[ "$(J .byRule[0].rule)" = "api_latency" ] || fail "byRule starts with $(J '.byRule[0].rule')"
say "stats: $(J .alerts) alerts, $(J .opened) incidents, $(J .resolved) resolved, mttr $(J .mttrSeconds)s"

say "the desk stops escalating a resolved incident"
BEFORE=$(curl -s "http://localhost:$PAGER_PORT/pages" | jq -r '.pages | length')
sleep 10
AFTER=$(curl -s "http://localhost:$PAGER_PORT/pages" | jq -r '.pages | length')
[ "$BEFORE" = "$AFTER" ] || fail "a resolved incident paged again ($BEFORE -> $AFTER)"

say "missing rows answer 404, bad bodies 400"
[ "$(get /v1/incidents/nope "$ANN")" = "404" ] || fail "unknown incident is not 404"
[ "$(get "/v1/services/nope/stats" "$ANN")" = "404" ] || fail "unknown service is not 404"
[ "$(post "/v1/incidents/$INC/evidence" "$ANN" '{"name":"x","body":""}')" = "400" ] || fail "empty evidence is not 400"
[ "$(get "/v1/evidence/nope/seal" "$ANN")" = "404" ] || fail "unknown evidence is not 404"

say "PASS"
