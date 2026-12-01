#!/usr/bin/env bash
# 062-payroll-run: Keycloak employees, Postgres payroll, S3 bank file, Mailpit
# remittance letters, Redis queues, a Python payroll desk and a Go banker.
# The employer's bank is a host mock. Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8090}"
BANKER_PORT="$((PORT + 1))"
PAYROLL_PORT="$((PORT + 2))"
MOCK_PORT="$((PORT + 3))"
BASE="http://localhost:$PORT"
BANKER="http://localhost:$BANKER_PORT"
PAYROLL="http://localhost:$PAYROLL_PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-062-body.json
MOCK_JS="/tmp/arcod-062-mock-$$.cjs"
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

# The employer's bank: accepts every run except one whose id starts with FAIL,
# and its reference is idempotent by run id.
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
    if (req.url === '/bank/payments' && req.method === 'POST') {
      seen += 1;
      if (String(payload.runId || '').startsWith('FAIL')) {
        return send(200, { ref: '', accepted: false, message: 'account blocked' });
      }
      return send(200, {
        ref: 'BANK-' + payload.runId,
        accepted: true,
        message: 'submitted ' + String(payload.count) + ' lines',
      });
    }
    send(404, { error: 'NotFound' });
  });
});
server.listen(Number(process.env.MOCK_PORT || 8093), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-062-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "$MOCK/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "$MOCK/healthz" >/dev/null || fail "bank mock did not start"

for _ in $(seq 1 180); do curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BASE/healthz" >/dev/null || fail "node edge did not become healthy"
for _ in $(seq 1 90); do curl -fsS "$BANKER/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BANKER/healthz" >/dev/null || fail "go banker is not healthy"
for _ in $(seq 1 90); do curl -fsS "$PAYROLL/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$PAYROLL/healthz" >/dev/null || fail "python payroll desk is not healthy"
say "health: node + go + python + keycloak + postgres + redis + s3 + mailpit + bank mock"

say "identity: anonymous 401, tokens for cat, dan, eve and ops"
[ "$(postc /v1/employees "" '{"name":"Anon","username":"anon","email":"anon@example.com","country":"DE","iban":"DE89370400440532013000","baseSalaryCents":100000}')" = "401" ] || fail "anonymous createEmployee must be 401"
CAT=$(token cat); DAN=$(token dan); EVE=$(token eve); OPS=$(token ops)
[ -n "$CAT" ] && [ -n "$DAN" ] && [ -n "$EVE" ] && [ -n "$OPS" ] || fail "token minting failed"

say "employees: admin only, username is unique"
[ "$(postc /v1/employees "$CAT" '{"name":"Cat","username":"cat","email":"cat@example.com","country":"DE","iban":"DE89370400440532013000","baseSalaryCents":500000}')" = "403" ] || fail "a regular user must not create employees"
CAT_BODY=$(jq -nc '{name:"Cat Developer",username:"cat",email:"cat@example.com",country:"DE",iban:"DE89370400440532013000",baseSalaryCents:500000}')
[ "$(postc /v1/employees "$OPS" "$CAT_BODY")" = "201" ] || fail "create cat employee: $(cat "$BODY")"
[ "$(J .username)" = "cat" ] || fail "cat username is $(J .username)"
DAN_BODY=$(jq -nc '{name:"Dan Designer",username:"dan",email:"dan@example.com",country:"FR",iban:"FR1420041010050500013M02606",baseSalaryCents:420000}')
[ "$(postc /v1/employees "$OPS" "$DAN_BODY")" = "201" ] || fail "create dan employee: $(cat "$BODY")"
EVE_BODY=$(jq -nc '{name:"Eve Temp",username:"eve",email:"eve@example.com",country:"DE",iban:"BAD-IBAN",baseSalaryCents:300000}')
[ "$(postc /v1/employees "$OPS" "$EVE_BODY")" = "201" ] || fail "create eve employee: $(cat "$BODY")"
[ "$(postc /v1/employees "$OPS" "$CAT_BODY")" = "409" ] || fail "duplicate username must be 409"
[ "$(getj /v1/employees "$OPS" | jq length)" = "3" ] || fail "admin must see three employees"
[ "$(getc /v1/employees "$CAT")" = "403" ] || fail "a regular user must not list employees"

say "timesheets: one per employee and month, own record only"
[ "$(postc /v1/timesheets "$CAT" '{"month":"2026-11","daysWorked":22,"overtimeHours":4}')" = "201" ] || fail "cat timesheet: $(cat "$BODY")"
[ "$(postc /v1/timesheets "$DAN" '{"month":"2026-11","daysWorked":20,"overtimeHours":0}')" = "201" ] || fail "dan timesheet: $(cat "$BODY")"
[ "$(postc /v1/timesheets "$EVE" '{"month":"2026-12","daysWorked":22,"overtimeHours":0}')" = "201" ] || fail "eve timesheet: $(cat "$BODY")"
[ "$(postc /v1/timesheets "$CAT" '{"month":"2026-11","daysWorked":22,"overtimeHours":4}')" = "409" ] || fail "duplicate timesheet must be 409"
[ "$(postc /v1/timesheets "$CAT" '{"month":"2026-13","daysWorked":22,"overtimeHours":0}')" = "400" ] || fail "bad month must be 400"
[ "$(postc /v1/timesheets "$CAT" '{"month":"2026-11","daysWorked":40,"overtimeHours":0}')" = "400" ] || fail "40 days must be 400"

say "run: Python computes payslips, totals are the sum of the lines"
[ "$(postc /v1/runs "$CAT" '{"month":"2026-12"}')" = "403" ] || fail "a regular user must not create a run"
[ "$(postc /v1/runs "$OPS" '{"month":"2026-11"}')" = "201" ] || fail "create run: $(cat "$BODY")"
RUN=$(J .id)
[ "$(J .phase)" = "draft" ] || fail "run phase is $(J .phase)"
[ "$(J .employeeCount)" = "2" ] || fail "run employees is $(J .employeeCount)"
[ "$(J .grossCents)" = "900568" ] || fail "run gross is $(J .grossCents)"
[ "$(J .taxCents)" = "187750" ] || fail "run tax is $(J .taxCents)"
[ "$(J .socialCents)" = "183932" ] || fail "run social is $(J .socialCents)"
[ "$(J .netCents)" = "528886" ] || fail "run net is $(J .netCents)"
[ "$(postc /v1/runs "$OPS" '{"month":"2026-11"}')" = "409" ] || fail "a second run for the same month must be 409"
[ "$(getj /v1/my/payslips "$CAT" | jq length)" = "1" ] || fail "cat must see one payslip"
[ "$(getj /v1/my/payslips "$CAT" | jq -r '.[0].netCents')" = "311250" ] || fail "cat net is wrong"
[ "$(getj /v1/my/payslips "$DAN" | jq -r '.[0].netCents')" = "217636" ] || fail "dan net is wrong"
[ "$(getj /v1/my/payslips "$OPS" | jq length)" = "0" ] || fail "ops has no payslips"

say "draft has no bank file; approve is admin only and moves the run to paid"
[ "$(getc "/v1/runs/$RUN/bank-file" "$OPS")" = "409" ] || fail "draft bank file must be 409"
[ "$(postc "/v1/runs/$RUN/approve" "$CAT" '{}')" = "403" ] || fail "a regular user must not approve"
[ "$(postc "/v1/runs/$RUN/approve" "$OPS" '{}')" = "200" ] || fail "approve must be 200: $(cat "$BODY")"
[ "$(J .phase)" = "paid" ] || fail "run phase is $(J .phase): $(cat "$BODY")"
[ "$(J .bankRef)" = "BANK-$RUN" ] || fail "bank ref is $(J .bankRef)"
[ "$(J .bankKey)" = "payroll/$RUN/bank.csv" ] || fail "bank key is $(J .bankKey)"
[ "$(postc "/v1/runs/$RUN/approve" "$OPS" '{}')" = "409" ] || fail "a second approve must be 409"

say "bank file: exact text/csv bytes from S3, admin only"
HEAD=$(curl -sS -o "$BODY" -w "%{http_code} %{content_type}" "$BASE/v1/runs/$RUN/bank-file" -H "authorization: Bearer $OPS")
[ "$HEAD" = "200 text/csv" ] || fail "bank file download is $HEAD"
grep -q "employee,iban,amount_eur,reference" "$BODY" || fail "bank file has no header"
grep -q "Cat Developer,DE89370400440532013000,3112.50,2026-11-cat" "$BODY" || fail "bank file has no cat line"
grep -q "Dan Designer,FR1420041010050500013M02606,2176.36,2026-11-dan" "$BODY" || fail "bank file has no dan line"
[ "$(curl -sS -o /dev/null -w "%{http_code}" "$BASE/v1/runs/$RUN/bank-file" -H "authorization: Bearer $CAT")" = "403" ] || fail "a regular user must not read the bank file"
[ "$(curl -sS -o /dev/null -w "%{http_code}" "$BASE/v1/runs/$RUN/bank-file")" = "401" ] || fail "anonymous bank file must be 401"

say "go reconcile consumer: two valid IBANs, zero mismatches"
STATE=""
for _ in $(seq 1 80); do
  STATE=$(getj "/v1/runs/$RUN/reconciliation" "$OPS" | jq -r .state)
  [ "$STATE" != "pending" ] && break
  sleep 0.25
done
[ "$STATE" = "ok" ] || fail "reconciliation state is $STATE: $(cat "$BODY")"
[ "$(J .lines)" = "2" ] || fail "reconciliation lines is $(J .lines)"
[ "$(J .mismatched)" = "0" ] || fail "reconciliation mismatches is $(J .mismatched)"

say "python audit consumer: one paid run, net total"
for _ in $(seq 1 80); do
  printf "%s" "$(curl -sS "$PAYROLL/v1/payroll/audit")" > "$BODY"
  [ "$(J .runs)" = "1" ] && break
  sleep 0.25
done
[ "$(J .runs)" = "1" ] || fail "audit runs is $(J .runs)"
[ "$(J .netCents)" = "528886" ] || fail "audit net is $(J .netCents)"

say "remittance letters: one per employee through Mailpit"
MESSAGES=""
for _ in $(seq 1 80); do
  MESSAGES=$(docker compose -f "$COMPOSE" exec -T mailpit wget -qO- "http://127.0.0.1:8025/api/v1/messages?limit=50" 2>/dev/null || true)
  printf "%s" "$MESSAGES" | grep -q "dan@example.com" && break
  sleep 0.25
done
printf "%s" "$MESSAGES" | grep -q "cat@example.com" || fail "no letter to cat"
printf "%s" "$MESSAGES" | grep -q "dan@example.com" || fail "no letter to dan"
printf "%s" "$MESSAGES" | grep -q "Payslip 2026-11 paid" || fail "no paid subject"
printf "%s" "$MESSAGES" | grep -q "3112.50" || fail "letter does not carry cat net"

say "stats: SQL counts and sums plus the Python audit tiles"
[ "$(getc /v1/stats "$CAT")" = "403" ] || fail "customer stats must be 403"
[ "$(getc /v1/stats "$OPS")" = "200" ] || fail "admin stats must be 200"
[ "$(J .employees)" = "3" ] || fail "stats employees is $(J .employees)"
[ "$(J .runs)" = "1" ] || fail "stats runs is $(J .runs)"
[ "$(J .paid)" = "1" ] || fail "stats paid is $(J .paid)"
[ "$(J .payslips)" = "2" ] || fail "stats payslips is $(J .payslips)"
[ "$(J .grossCents)" = "900568" ] || fail "stats gross is $(J .grossCents)"
[ "$(J .netCents)" = "528886" ] || fail "stats net is $(J .netCents)"
[ "$(J .auditRuns)" = "1" ] || fail "stats audit runs is $(J .auditRuns)"
[ "$(J .auditNetCents)" = "528886" ] || fail "stats audit net is $(J .auditNetCents)"

say "go banker refuses an invalid IBAN: the run is blocked, no payment file"
[ "$(postc /v1/runs "$OPS" '{"month":"2026-12"}')" = "201" ] || fail "december run: $(cat "$BODY")"
BAD_RUN=$(J .id)
[ "$(J .employeeCount)" = "1" ] || fail "december employees is $(J .employeeCount)"
[ "$(postc "/v1/runs/$BAD_RUN/approve" "$OPS" '{}')" = "409" ] || fail "invalid IBAN must be 409: $(cat "$BODY")"
[ "$(getj "/v1/runs/$BAD_RUN" "$OPS" | jq -r .phase)" = "blocked" ] || fail "bad run phase is not blocked"
case "$(getj "/v1/runs/$BAD_RUN" "$OPS" | jq -r .failReason)" in
  *"invalid IBAN"*) ;;
  *) fail "bad run reason is $(J .failReason)" ;;
esac
[ "$(getc "/v1/runs/$BAD_RUN/bank-file" "$OPS")" = "409" ] || fail "blocked run must have no bank file"
[ "$(curl -sS "http://localhost:$MOCK_PORT/healthz" | jq -r .seen)" = "1" ] || fail "the bank must be called exactly once"

say "stats after the blocked run; audit did not move; no dead letters"
[ "$(getc /v1/stats "$OPS")" = "200" ] || fail "admin stats after blocked run"
[ "$(J .runs)" = "2" ] || fail "stats runs is $(J .runs)"
[ "$(J .paid)" = "1" ] || fail "stats paid is $(J .paid)"
[ "$(J .blocked)" = "1" ] || fail "stats blocked is $(J .blocked)"
[ "$(J .payslips)" = "3" ] || fail "stats payslips is $(J .payslips)"
[ "$(J .auditRuns)" = "1" ] || fail "audit moved after a blocked run"
[ "$(J .auditNetCents)" = "528886" ] || fail "audit net moved after a blocked run"
[ "$(getj /v1/dead | jq length)" = "0" ] || fail "dead letters: $(cat "$BODY")"

say "PASS"
