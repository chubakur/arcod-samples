#!/usr/bin/env bash
# 059-course-platform: Keycloak sign-in, Postgres courses, Redis queue + kv,
# MinIO videos/renditions/certificates and Mailpit letters. A Node consumer
# probes the uploaded video through a host transcoder mock, a Go consumer keeps
# per-student completion counters in kv, a Python service grades quiz answers,
# and a Node consumer writes the certificate to S3. Ends with PASS.
set -euo pipefail
cd "$(dirname "$0")"

PORT="${PORT:-8091}"
PROG_PORT="$((PORT + 1))"
GRADE_PORT="$((PORT + 2))"
MOCK_PORT="$((PORT + 3))"
BASE="http://localhost:$PORT"
PROG="http://localhost:$PROG_PORT"
GRADE="http://localhost:$GRADE_PORT"
MOCK="http://localhost:$MOCK_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD="${ARCOD:-arcod}"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-059-body.json
MOCK_JS="/tmp/arcod-059-mock-$$.cjs"
MOCK_PID=""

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
  if [ -n "$MOCK_PID" ]; then kill "$MOCK_PID" >/dev/null 2>&1 || true; fi
  rm -f "$MOCK_JS"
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
filec() { curl -sS -o "$BODY" -w "%{http_code} %{content_type}" "$BASE$1" -H "authorization: Bearer ${2:-none}"; }

docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W050 on Go bodies is the known mixed-language warning)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
docker compose -f "$COMPOSE" up -d --wait >/dev/null 2>&1 || docker compose -f "$COMPOSE" up -d >/dev/null

# The transcoder vendor is a host process, like a third-party probe API.
cat > "$MOCK_JS" <<'MOCK_JS'
const http = require('http');
const crypto = require('crypto');
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    const send = (code, value) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(value));
    };
    if (req.url === '/healthz') return send(200, { ok: true });
    if (req.url === '/v1/inspect' && req.method === 'POST') {
      let payload = {};
      try { payload = JSON.parse(body || '{}'); } catch (error) {}
      const size = Number(payload.sizeBytes || 0);
      if (!size) return send(400, { error: 'empty' });
      const durationSec = Math.max(1, Math.round(size / 512));
      const digest = crypto.createHash('sha256')
        .update(String(payload.name || '') + ':' + size)
        .digest('hex').slice(0, 16);
      return send(200, { durationSec, rendition: '720p', checksum: digest });
    }
    send(404, { error: 'NotFound' });
  });
});
server.listen(Number(process.env.MOCK_PORT || 8094), '0.0.0.0');
MOCK_JS
MOCK_PORT="$MOCK_PORT" node "$MOCK_JS" >/tmp/arcod-059-mock.log 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do curl -fsS "$MOCK/healthz" >/dev/null 2>&1 && break; sleep 0.25; done
curl -fsS "$MOCK/healthz" >/dev/null || fail "transcoder mock did not start"

for _ in $(seq 1 150); do curl -fsS "$BASE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$BASE/healthz" >/dev/null || fail "node service did not become healthy"
for _ in $(seq 1 90); do curl -fsS "$PROG/v1/progress/ping" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$PROG/v1/progress/ping" | jq -e ".ok == true" >/dev/null || fail "go progress ping failed"
for _ in $(seq 1 90); do curl -fsS "$GRADE/healthz" >/dev/null 2>&1 && break; sleep 1; done
curl -fsS "$GRADE/healthz" >/dev/null || fail "python grader is not healthy"
say "health: node + go + python + keycloak + postgres + queue + s3 + mailpit + transcoder mock"

say "python grader: 3 of 3 is 100, spacing and case do not matter"
GRADE_BODY='{"answers":[" ALPHA ","beta","gamma"],"key":["alpha","beta","gamma"],"passScore":80}'
[ "$(curl -sS -o "$BODY" -w "%{http_code}" -X POST "$GRADE/v1/grade" -H "content-type: application/json" -d "$GRADE_BODY")" = "200" ] || fail "direct grader call failed"
[ "$(J .score)" = "100" ] || fail "grader score is $(J .score)"
[ "$(J .passed)" = "true" ] || fail "grader must pass a full score"

say "identity: anonymous 401, tokens for ann, ben and cat"
[ "$(postc /v1/courses "" '{"title":"x","summary":"","priceCents":0,"instructorEmail":"x@y.z"}')" = "401" ] || fail "anonymous create must be 401"
ANN=$(token ann); BEN=$(token ben); CAT=$(token cat)
[ -n "$ANN" ] && [ -n "$BEN" ] && [ -n "$CAT" ] || fail "token minting failed"

say "course: ann opens a draft, nothing is public yet"
COURSE_BODY=$(jq -n '{title:"Rust in Practice",summary:"Ownership, borrows and async",priceCents:4900,instructorEmail:"ann@example.com"}')
[ "$(postc /v1/courses "$ANN" "$COURSE_BODY")" = "201" ] || fail "course create must be 201: $(cat "$BODY")"
COURSE=$(J .id)
[ "$(J .status)" = "draft" ] || fail "fresh course must be draft"
[ "$(getj /v1/courses | jq length)" = "0" ] || fail "draft course leaked into the catalogue"
[ "$(getc "/v1/courses/$COURSE/lessons")" = "200" ] || fail "lessons of a draft course must be readable"
[ "$(J length)" = "0" ] || fail "fresh course must have no lessons"

say "video: S3 upload, queue, host transcoder, Node consumer flips the lesson"
VIDEO=$(printf 'video-bytes-%.0s' $(seq 1 300))
LESSON_BODY=$(jq -n --arg video "$VIDEO" '{title:"Ownership",position:1,video:$video}')
[ "$(postc "/v1/courses/$COURSE/lessons" "$BEN" "$LESSON_BODY")" = "403" ] || fail "non-owner addLesson must be 403"
[ "$(postc "/v1/courses/$COURSE/lessons" "$ANN" "$LESSON_BODY")" = "201" ] || fail "owner addLesson must be 201: $(cat "$BODY")"
LESSON=$(J .id)
[ "$(J .status)" = "processing" ] || fail "fresh lesson must be processing"
[ "$(J .videoKey)" = "videos/$COURSE/$LESSON.mp4" ] || fail "video key is $(J .videoKey)"
for _ in $(seq 1 160); do
  getc "/v1/courses/$COURSE/lessons" >/dev/null
  [ "$(J '.[0].status')" = "ready" ] && break
  sleep 0.25
done
[ "$(J '.[0].status')" = "ready" ] || fail "lesson stuck in $(J '.[0].status')"
DURATION=$(J '.[0].durationSec')
[ "$DURATION" -ge 1 ] || fail "transcoder duration is $DURATION"
[ "$(J '.[0].readyAt != null')" = "true" ] || fail "readyAt is missing"

say "publish: requires a ready lesson, then the catalogue shows it"
[ "$(postc "/v1/courses/$COURSE/publish" "$BEN" '{}')" = "403" ] || fail "non-owner publish must be 403"
[ "$(postc "/v1/courses/$COURSE/publish" "$ANN" '{}')" = "200" ] || fail "publish must be 200"
[ "$(J .status)" = "published" ] || fail "course is $(J .status) after publish"
[ "$(getj /v1/courses | jq length)" = "1" ] || fail "published course is missing from the catalogue"

say "quiz: the key stays hidden; the edge asks Python for the score"
QUIZ_BODY='{"answers":["alpha","beta","gamma"],"passScore":80}'
[ "$(postc "/v1/courses/$COURSE/lessons/$LESSON/quiz" "$BEN" "$QUIZ_BODY")" = "403" ] || fail "non-owner quiz must be 403"
[ "$(postc "/v1/courses/$COURSE/lessons/$LESSON/quiz" "$ANN" "$QUIZ_BODY")" = "201" ] || fail "owner quiz must be 201: $(cat "$BODY")"
[ "$(J '.answerKey | length')" = "3" ] || fail "answer key must hold three entries"
[ "$(postc "/v1/courses/$COURSE/lessons/$LESSON/quiz" "$ANN" "$QUIZ_BODY")" = "409" ] || fail "second quiz must be 409"

say "enrolment: idempotent, two students, welcome letter path"
[ "$(postc "/v1/courses/$COURSE/enrollments" "$BEN" '{"studentEmail":"ben@example.com"}')" = "201" ] || fail "ben enrol must be 201: $(cat "$BODY")"
ENROL_BEN=$(J .id)
BEN_ID=$(J .studentId)
[ "$(postc "/v1/courses/$COURSE/enrollments" "$BEN" '{"studentEmail":"ben@example.com"}')" = "200" ] || fail "ben replay must be 200"
[ "$(J .id)" = "$ENROL_BEN" ] || fail "replay must return the same enrolment"
[ "$(postc "/v1/courses/$COURSE/enrollments" "$CAT" '{"studentEmail":"cat@example.com"}')" = "201" ] || fail "cat enrol must be 201"
[ "$(getj /v1/enrollments "$BEN" | jq length)" = "1" ] || fail "ben must see one enrolment"

say "completion: SQL row plus a Go counter, a replay is a no-op"
[ "$(postc "/v1/courses/$COURSE/lessons/$LESSON/complete" "$BEN" '{}')" = "201" ] || fail "complete must be 201: $(cat "$BODY")"
PROGRESS=$(J .id)
[ "$(postc "/v1/courses/$COURSE/lessons/$LESSON/complete" "$BEN" '{}')" = "200" ] || fail "complete replay must be 200"
[ "$(J .id)" = "$PROGRESS" ] || fail "replay must return the same progress row"
for _ in $(seq 1 80); do
  GOT=$(curl -sS "$PROG/v1/progress/$COURSE/$BEN_ID" | jq -r .completed 2>/dev/null || echo 0)
  [ "$GOT" = "1" ] && break
  sleep 0.25
done
[ "$GOT" = "1" ] || fail "go counter is $GOT, expected 1"
curl -sS "$PROG/v1/progress/$COURSE/$BEN_ID" | jq -e --arg lesson "$LESSON" '.lastLesson == $lesson' >/dev/null || fail "go lastLesson is wrong"

say "quiz attempts: a wrong answer fails, a retry passes"
[ "$(postc "/v1/courses/$COURSE/lessons/$LESSON/quiz/attempt" "$BEN" '{"answers":["alpha","WRONG","gamma"]}')" = "201" ] || fail "wrong attempt must be 201: $(cat "$BODY")"
[ "$(J .score)" = "67" ] || fail "wrong attempt score is $(J .score)"
[ "$(J .passed)" = "false" ] || fail "wrong attempt must not pass"
[ "$(postc "/v1/courses/$COURSE/certificate" "$BEN" '{}')" = "409" ] || fail "certificate before a pass must be 409"
[ "$(postc "/v1/courses/$COURSE/lessons/$LESSON/quiz/attempt" "$BEN" '{"answers":["alpha","beta","gamma"]}')" = "201" ] || fail "good attempt must be 201: $(cat "$BODY")"
[ "$(J .score)" = "100" ] || fail "good attempt score is $(J .score)"
[ "$(J .passed)" = "true" ] || fail "good attempt must pass"
[ "$(postc "/v1/courses/$COURSE/certificate" "$CAT" '{}')" = "409" ] || fail "cat without completion must be 409"

say "certificate: cross-runtime gate, S3 consumer, exact JSON bytes"
[ "$(postc "/v1/courses/$COURSE/certificate" "$BEN" '{}')" = "201" ] || fail "certificate request must be 201: $(cat "$BODY")"
CERT=$(J .id)
SERIAL=$(J .serial)
[ "$(J .status)" = "queued" ] || fail "fresh certificate must be queued"
[ "$(postc "/v1/courses/$COURSE/certificate" "$BEN" '{}')" = "200" ] || fail "certificate replay must be 200"
[ "$(J .id)" = "$CERT" ] || fail "replay must return the same certificate"
HEAD=""
for _ in $(seq 1 160); do
  HEAD=$(filec "/v1/certificates/$CERT/file" "$BEN")
  [ "$HEAD" = "200 application/json" ] && break
  sleep 0.25
done
[ "$HEAD" = "200 application/json" ] || fail "certificate download is $HEAD"
[ "$(J .serial)" = "$SERIAL" ] || fail "certificate body serial is $(J .serial)"
[ "$(J .courseId)" = "$COURSE" ] || fail "certificate body course is wrong"
[ "$(filec "/v1/certificates/$CERT/file" "$CAT" | cut -d' ' -f1)" = "403" ] || fail "cat must not read ben's certificate"
[ "$(filec "/v1/certificates/$CERT/file" "$ANN" | cut -d' ' -f1)" = "200" ] || fail "instructor must read the certificate"

say "stats: instructor sees counts, not scans"
[ "$(getc "/v1/courses/$COURSE/stats" "$BEN")" = "403" ] || fail "student stats must be 403"
[ "$(getc "/v1/courses/$COURSE/stats" "$ANN")" = "200" ] || fail "owner stats must be 200"
[ "$(J .lessons)" = "1" ] || fail "stats lessons is $(J .lessons)"
[ "$(J .enrollments)" = "2" ] || fail "stats enrolments is $(J .enrollments)"
[ "$(J .completions)" = "1" ] || fail "stats completions is $(J .completions)"
[ "$(J .certificates)" = "1" ] || fail "stats certificates is $(J .certificates)"

say "dead letters: every consumer finished without retries"
[ "$(getj /v1/dead | jq length)" = "0" ] || fail "dead letters: $(cat "$BODY")"

say "PASS"
