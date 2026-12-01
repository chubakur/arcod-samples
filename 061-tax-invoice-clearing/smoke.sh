#!/usr/bin/env bash
# 061-tax-invoice-clearing: Keycloak companies, Postgres batches/invoices, S3
# objects and receipts, Mailpit letters, Redis queues, a Go validator and a
# Python rate/audit desk. The tax authority is a host mock.
# Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8096}"
VALIDATOR_PORT="$((PORT + 1))"
TAXDESK_PORT="$((PORT + 2))"
MOCK_PORT="$((PORT + 3))"
BASE="http://localhost:$PORT"
VALIDATOR="http://localhost:$VALIDATOR_PORT"
TAXDESK="http://localhost:$TAXDESK_PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-061-body.json
MOCK_JS="/tmp/arcod-061-mock-$$.cjs"
MOCK_PID=""

say() { printf "\n== %s\n" "$*"; }
fail() { printf "FAIL: %s\n" "$*" >&2; exit 1; }
J() { jq -r "$1" "${2:-$BODY}"; }

arcod_run() {
  if [ -n "$ARCOD_JS" ]; then node "$ARCOD_JS" "$@"; else arcod "$@"; fi
}

cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose -f "$COMPOSE" logs --tail 200 >&2 || true; fi
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK_JS"
}
trap cleanup EXIT

# Keycloak publishes no port: tokens are minted inside the compose network.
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

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --build --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d --build >/dev/null

# The tax authority is one host process: it accepts everything except a tax id
# that starts with BADS, and its reference is idempotent by batch id.
cat > "$MOCK_JS" <<'MOCK_JS'
const http = require('http');
let seen = 0;
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    const send = (code, value) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(value));
    };
    let payload = {};
    try { payload = JSON.parse(body || '{}'); } catch (error) {}
    if (req.url === '/healthz') return send(200, { ok: true, seen });
    if (req.url === '/tax/submit' && req.method === 'POST') {
      seen += 1;
      if (String(payload.taxId || '').startsWith('BADS')) {
        return send(200, { ref: '', accepted: false, message: 'tax id blocked' });
      }
      return send(200, { ref: 'TAX-' + payload.batchId, accepted: true, message: 'registered' });
    }
    send(404, { error: 'NotFound' });
  });
});
server.listen(Number(process.env.MOCK_PORT || 8099), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-061-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "$MOCK/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "$MOCK/healthz" >/dev/null || fail "tax authority mock did not start"

for _ in $(seq 1 180); do curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BASE/healthz" >/dev/null || fail "node edge did not become healthy"
for _ in $(seq 1 90); do curl -fsS "$VALIDATOR/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$VALIDATOR/healthz" >/dev/null || fail "go validator is not healthy"
for _ in $(seq 1 90); do curl -fsS "$TAXDESK/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$TAXDESK/healthz" >/dev/null || fail "python tax desk is not healthy"
say "health: node + go + python + keycloak + postgres + redis + s3 + mailpit + tax authority mock"

say "python rate table: DE 19%, FR 20%, an unknown country is 400"
[ "$(curl -sS -o "$BODY" -w "%{http_code}" "$TAXDESK/v1/rates/DE")" = "200" ] || fail "direct DE rate failed"
[ "$(J .rateBps)" = "1900" ] || fail "DE rate is $(J .rateBps)"
[ "$(curl -sS "$TAXDESK/v1/rates/FR" | jq -r .rateBps)" = "2000" ] || fail "FR rate is not 2000"
[ "$(curl -sS -o "$BODY" -w "%{http_code}" "$TAXDESK/v1/rates/ZZ")" = "400" ] || fail "unknown country must be 400"

say "identity: anonymous 401, tokens for ann, ben and ops"
[ "$(postc /v1/companies "" '{"name":"Anon","taxId":"ANON-1","email":"anon@example.com","country":"DE"}')" = "401" ] || fail "anonymous createCompany must be 401"
ANN=$(token ann); BEN=$(token ben); OPS=$(token ops)
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$OPS" ] || fail "token minting failed"

say "company: Python resolves the rate, tax id is unique, customer sees own"
COMPANY_BODY=$(jq -nc '{name:"Ann GmbH",taxId:"DE-ANN-1",email:"ann@example.com",country:"DE"}')
[ "$(postc /v1/companies "$ANN" "$COMPANY_BODY")" = "201" ] || fail "createCompany must be 201: $(cat "$BODY")"
COMPANY=$(J .id)
[ "$(J .vatRateBps)" = "1900" ] || fail "company rate is $(J .vatRateBps)"
[ "$(J .currency)" = "EUR" ] || fail "company currency is $(J .currency)"
[ "$(postc /v1/companies "$ANN" "$COMPANY_BODY")" = "409" ] || fail "duplicate tax id must be 409"
[ "$(postc /v1/companies "$BEN" '{"name":"Bad","taxId":"FR-ZZ","email":"ben@example.com","country":"ZZ"}')" = "400" ] || fail "unknown country must be 400"
[ "$(postc /v1/companies "$BEN" '{"name":"Ben SARL","taxId":"FR-BEN-1","email":"ben@example.com","country":"FR"}')" = "201" ] || fail "ben company must be 201"
[ "$(J .vatRateBps)" = "2000" ] || fail "ben rate is $(J .vatRateBps)"
BEN_COMPANY=$(J .id)
[ "$(getj /v1/companies "$ANN" | jq length)" = "1" ] || fail "ann must see one company"
[ "$(getj /v1/companies "$OPS" | jq length)" = "2" ] || fail "admin must see two companies"

say "batch: Go reads the S3 object, the tax receipt is written, phase accepted"
INVOICES=$(jq -nc '[{number:"A-1",netCents:10000},{number:"A-2",netCents:25000}]')
BATCH_BODY=$(jq -nc --arg company "$COMPANY" --arg invoices "$INVOICES" '{companyId:$company,invoicesJson:$invoices}')
[ "$(postc /v1/batches "$ANN" "$BATCH_BODY")" = "201" ] || fail "createBatch must be 201: $(cat "$BODY")"
BATCH=$(J .id)
[ "$(J .phase)" = "accepted" ] || fail "batch phase is $(J .phase): $(cat "$BODY")"
[ "$(J .invoiceCount)" = "2" ] || fail "invoice count is $(J .invoiceCount)"
[ "$(J .netCents)" = "35000" ] || fail "net is $(J .netCents)"
[ "$(J .vatCents)" = "6650" ] || fail "vat is $(J .vatCents)"
[ "$(J .grossCents)" = "41650" ] || fail "gross is $(J .grossCents)"
[ "$(J .authorityRef)" = "TAX-$BATCH" ] || fail "authority ref is $(J .authorityRef)"
[ "$(J .receiptKey)" = "receipts/$BATCH.txt" ] || fail "receipt key is $(J .receiptKey)"

say "receipt: exact text bytes from S3, owner or admin only"
HEAD=$(curl -sS -o "$BODY" -w "%{http_code} %{content_type}" "$BASE/v1/batches/$BATCH/receipt" -H "authorization: Bearer $ANN")
[ "$HEAD" = "200 text/plain" ] || fail "receipt download is $HEAD"
grep -q "DE-ANN-1" "$BODY" || fail "receipt does not name the tax id"
grep -q "416.50" "$BODY" || fail "receipt does not carry the gross"
[ "$(curl -sS -o /dev/null -w "%{http_code}" "$BASE/v1/batches/$BATCH/receipt" -H "authorization: Bearer $BEN")" = "403" ] || fail "a stranger must not read the receipt"
[ "$(curl -sS -o /dev/null -w "%{http_code}" "$BASE/v1/batches/$BATCH/receipt")" = "401" ] || fail "anonymous receipt must be 401"
[ "$(getc "/v1/batches/$BATCH" "$BEN")" = "403" ] || fail "a stranger must not read the batch"

say "go archive consumer: the object key lands in Redis behind the API"
KEY=""
for _ in $(seq 1 80); do
  KEY=$(getj "/v1/batches/$BATCH/fingerprint" "$ANN" | jq -r .key)
  [ "$KEY" != "null" ] && break
  sleep 0.25
done
[ "$KEY" = "batches/$BATCH.json" ] || fail "fingerprint is $KEY"

say "python audit consumer: one accepted batch, VAT total"
for _ in $(seq 1 80); do
  printf "%s" "$(curl -sS "$TAXDESK/v1/audit")" > "$BODY"
  [ "$(J .batches)" = "1" ] && break
  sleep 0.25
done
[ "$(J .batches)" = "1" ] || fail "audit batches is $(J .batches)"
[ "$(J .vatCents)" = "6650" ] || fail "audit VAT is $(J .vatCents)"

say "duplicate invoice number: rejected by Go, the audit counter does not move"
DUP_COMPANY=$(curl -sS -X POST "$BASE/v1/companies" -H "content-type: application/json" -H "authorization: Bearer $ANN" -d '{"name":"Ann Dup","taxId":"DE-DUP-1","email":"ann@example.com","country":"DE"}' | jq -r .id)
DUP_INVOICES=$(jq -nc '[{number:"D-1",netCents:5000},{number:"D-1",netCents:6000}]')
DUP_BODY=$(jq -nc --arg company "$DUP_COMPANY" --arg invoices "$DUP_INVOICES" '{companyId:$company,invoicesJson:$invoices}')
[ "$(postc /v1/batches "$ANN" "$DUP_BODY")" = "201" ] || fail "duplicate batch must answer 201: $(cat "$BODY")"
DUP_BATCH=$(J .id)
[ "$(J .phase)" = "rejected" ] || fail "duplicate batch phase is $(J .phase)"
case "$(J .failReason)" in *"duplicate invoice number"*) ;; *) fail "duplicate reason is $(J .failReason)";; esac
[ "$(curl -sS "$TAXDESK/v1/audit" | jq -r .batches)" = "1" ] || fail "audit moved after a rejected batch"

say "tax authority refusal: the Go verdict is valid, the authority rejects"
BAD_COMPANY=$(curl -sS -X POST "$BASE/v1/companies" -H "content-type: application/json" -H "authorization: Bearer $ANN" -d '{"name":"Bad Ltd","taxId":"BADS-1","email":"bad@example.com","country":"GB"}' | jq -r .id)
BAD_INVOICES=$(jq -nc '[{number:"B-1",netCents:10000}]')
BAD_BODY=$(jq -nc --arg company "$BAD_COMPANY" --arg invoices "$BAD_INVOICES" '{companyId:$company,invoicesJson:$invoices}')
[ "$(postc /v1/batches "$ANN" "$BAD_BODY")" = "201" ] || fail "BADS batch must answer 201: $(cat "$BODY")"
BAD_BATCH=$(J .id)
[ "$(J .phase)" = "rejected" ] || fail "BADS batch phase is $(J .phase)"
case "$(J .failReason)" in *"authority rejected"*) ;; *) fail "BADS reason is $(J .failReason)";; esac
[ "$(J .authorityRef)" = "null" ] || fail "rejected batch stored an authority ref"

say "input guards: bad JSON 400, empty array 400, foreign company 403"
[ "$(postc /v1/batches "$ANN" "$(jq -nc --arg company "$COMPANY" '{companyId:$company,invoicesJson:"not-json"}')")" = "400" ] || fail "bad JSON must be 400"
[ "$(postc /v1/batches "$ANN" "$(jq -nc --arg company "$COMPANY" '{companyId:$company,invoicesJson:"[]"}')")" = "400" ] || fail "empty array must be 400"
[ "$(postc /v1/batches "$BEN" "$BATCH_BODY")" = "403" ] || fail "ben must not upload into ann's company"

say "letters: accepted and rejected, both through Mailpit"
MESSAGES=""
for _ in $(seq 1 80); do
  MESSAGES=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=50" 2>/dev/null || true)
  printf "%s" "$MESSAGES" | grep -q "bad@example.com" && break
  sleep 0.25
done
printf "%s" "$MESSAGES" | grep -q "ann@example.com" || fail "no letter to ann"
printf "%s" "$MESSAGES" | grep -q "bad@example.com" || fail "no rejection letter to bad"
printf "%s" "$MESSAGES" | grep -q "accepted" || fail "no accepted letter"
printf "%s" "$MESSAGES" | grep -q "rejected" || fail "no rejected letter"

say "stats: SQL counts and sums, plus the Python audit tiles"
[ "$(getc /v1/stats "$ANN")" = "403" ] || fail "customer stats must be 403"
[ "$(getc /v1/stats "$OPS")" = "200" ] || fail "admin stats must be 200"
[ "$(J .batches)" = "3" ] || fail "stats batches is $(J .batches)"
[ "$(J .accepted)" = "1" ] || fail "stats accepted is $(J .accepted)"
[ "$(J .rejected)" = "2" ] || fail "stats rejected is $(J .rejected)"
[ "$(J .invoices)" = "5" ] || fail "stats invoices is $(J .invoices)"
[ "$(J .netCents)" = "35000" ] || fail "stats net is $(J .netCents)"
[ "$(J .vatCents)" = "6650" ] || fail "stats VAT is $(J .vatCents)"
[ "$(J .auditBatches)" = "1" ] || fail "stats audit batches is $(J .auditBatches)"
[ "$(J .auditVatCents)" = "6650" ] || fail "stats audit VAT is $(J .auditVatCents)"

say "lists and dead letters"
[ "$(getj /v1/batches "$ANN" | jq length)" = "3" ] || fail "ann must see three batches"
[ "$(getj /v1/batches "$BEN" | jq length)" = "0" ] || fail "ben must see no batches"
[ "$(getj /v1/dead | jq length)" = "0" ] || fail "dead letters: $(cat "$BODY")"

say "PASS"
