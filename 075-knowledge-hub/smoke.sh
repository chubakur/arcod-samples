#!/usr/bin/env bash
# 075-knowledge-hub: Postgres spaces/documents/chunks/search log, Redis queue,
# S3 document and chunk objects, an OpenAI-compatible model and Mailpit.
# Node door + Python chunker + Go content guard.
#
# The smoke uploads three documents, waits for the Python chunker and the Go
# guard, searches the index, asks a grounded question, reads the stats, and
# checks both letters and the absence of a secret in a clean document.
# Ends with PASS.
set -euo pipefail
trap 'echo "ERR line $LINENO: $BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")"

PORT="${PORT:-8101}"
CHUNKER_PORT="$((PORT + 1))"
GUARD_PORT="$((PORT + 2))"
BASE="http://localhost:$PORT"
CHUNKER_BASE="http://localhost:$CHUNKER_PORT"
GUARD_BASE="http://localhost:$GUARD_PORT"
COMPOSE=".arcod/build/docker-compose.yml"
ARCOD_JS="${ARCOD_JS:-}"
BODY=/tmp/arcod-075-body.json
MAIL=/tmp/arcod-075-mail.json
MOCKLOG=/tmp/arcod-075-mock.log
LOG=/tmp/arcod-075.log
MOCK_PID=""
RUN_PID=""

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
  if [ "$rc" -ne 0 ]; then
    docker compose -f "$COMPOSE" logs --tail 200 >&2 || true
  fi
  [ -n "$RUN_PID" ] && kill "$RUN_PID" >/dev/null 2>&1 || true
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" >/dev/null 2>&1 || true
  docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

if [ -f "$COMPOSE" ]; then docker compose -f "$COMPOSE" down -v >/dev/null 2>&1 || true; fi
rm -rf .arcod
pkill -f '075-knowledge-hub/mocks/upstream.mjs' >/dev/null 2>&1 || true

say "check"
CHECK_OUT="$(arcod_run check 2>&1 || true)"
ERRORS="$(printf "%s\n" "$CHECK_OUT" | grep -E " error " || true)"
if [ -n "$ERRORS" ]; then printf "%s\n" "$CHECK_OUT" >&2; fail "check reports errors"; fi
say "check: 0 errors (W012 for absent examples is expected)"

say "build"
arcod_run build --impl --port "$PORT" >/dev/null
echo built

say "upstream mock on :9099"
node mocks/upstream.mjs >"$MOCKLOG" 2>&1 &
MOCK_PID=$!
disown "$MOCK_PID" 2>/dev/null || true
for _ in $(seq 1 40); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:9099/healthz 2>/dev/null || true)" = "200" ] && break
  sleep 0.25
done
[ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:9099/healthz 2>/dev/null || true)" = "200" ] || { cat "$MOCKLOG"; fail "mock did not start"; }

say "run"
arcod_run run --impl --port "$PORT" >"$LOG" 2>&1 &
RUN_PID=$!
for _ in $(seq 1 180); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" 2>/dev/null || true)" = "200" ] && break
  sleep 1
done
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/healthz" 2>/dev/null || true)" = "200" ] || { tail -120 "$LOG"; fail "hub did not start"; }
for url in "$CHUNKER_BASE/v1/ping" "$GUARD_BASE/v1/ping"; do
  OK=""
  for _ in $(seq 1 120); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true)" = "200" ] && { OK=1; break; }
    sleep 1
  done
  [ -n "$OK" ] || { tail -120 "$LOG"; fail "worker did not start: $url"; }
done

say "create a space"
[ "$(post /v1/spaces '{"name":"Platform docs","ownerEmail":"ops@example.test"}')" = "201" ] || fail "createSpace must be 201"
SPACE=$(J .id); KEY=$(J .apiKey)
[ -n "$SPACE" ] && [ -n "$KEY" ] || fail "space id/key missing"
[ "$(J .ownerEmail)" = "ops@example.test" ] || fail "ownerEmail missing"
[ "$(post /v1/spaces '{"name":"","ownerEmail":"x@example.test"}')" = "400" ] || fail "empty name must be 400"

TEXT1='A vector database stores embeddings, which are numeric representations of text. A nearest neighbour query compares the query vector with every stored vector using cosine similarity. The database returns the closest chunks with their scores. An inverted file index can narrow the search, but an exact scan is simpler and is what this example does for a small knowledge space. Embeddings are produced by a model, and the same model must embed both the document chunks and the query, otherwise the distances are meaningless. Metadata filters such as a space or a document id are applied before ranking.'
TEXT2='A web server answers HTTP requests with JSON. It listens on a port, parses the method and path, and returns a status code. A reverse proxy can cache responses and retry a failed upstream. This document is about request routing, not about vector search.'
TEXT3='Runbook for the billing deploy. The access key AKIAABCDEFGHIJKLMNOP must never be committed. The test card 4111 1111 1111 1111 is used only in the sandbox. Rotate the password= value after the drill.'

upload() {
  local title="$1" text="$2" source="$3"
  local payload
  payload=$(jq -n --arg key "$KEY" --arg title "$title" --arg text "$text" --arg source "$source"     '{apiKey:$key,title:$title,text:$text,sourceUrl:$source}')
  [ "$(post /v1/documents "$payload")" = "202" ] || fail "upload $title must be 202"
  J .id
}

say "upload three documents"
DOC1=$(upload "Vector search" "$TEXT1" "https://example.test/vector")
DOC2=$(upload "Web server" "$TEXT2" "https://example.test/web")
DOC3=$(upload "Billing runbook" "$TEXT3" "https://example.test/runbook")
[ -n "$DOC1" ] && [ -n "$DOC2" ] && [ -n "$DOC3" ] || fail "document ids missing"

wait_doc() {
  local id="$1" phase="$2" scan="$3"
  for _ in $(seq 1 180); do
    get "/v1/documents/$id" >/dev/null || true
    local p s
    p=$(J .phase 2>/dev/null || true)
    s=$(J .scanPhase 2>/dev/null || true)
    if [ "$p" = "$phase" ] && [ "$s" = "$scan" ]; then return 0; fi
    sleep 0.5
  done
  printf "last document: "; cat "$BODY"; echo
  return 1
}

say "wait for chunker, indexer and guard"
wait_doc "$DOC1" indexed clean || fail "doc1 did not index/scan"
wait_doc "$DOC2" indexed clean || fail "doc2 did not index/scan"
wait_doc "$DOC3" indexed flagged || fail "doc3 did not flag"

get "/v1/documents/$DOC1" >/dev/null
[ "$(J .chunkCount)" -ge 2 ] || fail "doc1 must have at least two chunks"
[ "$(J .sha256 | wc -c | tr -d ' ')" = "65" ] || fail "sha256 must be 64 hex chars"
[ "$(J .scanFindings)" = "" ] || fail "clean document has findings"
[ "$(J .scanRisk)" = "0" ] || fail "clean document has risk"

get "/v1/documents/$DOC3" >/dev/null
[ "$(J .scanPhase)" = "flagged" ] || fail "secret document must be flagged"
[ "$(J .scanRisk)" -ge 35 ] || fail "flagged risk too low"
case "$(J .scanFindings)" in
  *private_key*|*aws_access_key*|*card_number*) ;;
  *) fail "findings do not name a rule: $(J .scanFindings)" ;;
esac

say "stats"
[ "$(get "/v1/spaces/$SPACE/stats")" = "200" ] || fail "stats must be 200"
[ "$(J .documents)" = "3" ] || fail "stats documents must be 3"
[ "$(J .indexed)" = "3" ] || fail "stats indexed must be 3"
[ "$(J .chunks)" -ge 4 ] || fail "stats chunks too low"
[ "$(J .flagged)" = "1" ] || fail "stats flagged must be 1"

say "document list"
[ "$(get "/v1/spaces/$SPACE/documents")" = "200" ] || fail "documents must be 200"
[ "$(J 'length')" = "3" ] || fail "document list must have three rows"

say "semantic search ranks the vector document first"
SEARCH=$(jq -n --arg key "$KEY" --arg q "vector database nearest neighbour store embeddings" '{apiKey:$key,query:$q,topK:4}')
[ "$(post /v1/search "$SEARCH")" = "200" ] || fail "search must be 200"
[ "$(J '.hits | length')" -ge 1 ] || fail "search returned no hits"
[ "$(J '.hits[0].documentId')" = "$DOC1" ] || fail "wrong top hit: $(J '.hits[0] | {documentId,score}')"
jq -e '.hits[0].score > 0' "$BODY" >/dev/null || fail "top score must be positive"
[ "$(J '.scanned')" -ge 4 ] || fail "scanned count too low"

say "search edges"
[ "$(post /v1/search "$(jq -n --arg key "$KEY" '{apiKey:$key,query:""}')")" = "400" ] || fail "empty query must be 400"
[ "$(post /v1/search '{"apiKey":"kb_missing","query":"anything"}')" = "404" ] || fail "unknown key must be 404"
[ "$(post /v1/search "$(jq -n --arg key "$KEY" '{apiKey:$key,query:"x",topK:0}')")" = "400" ] || fail "topK 0 must be 400"

say "grounded answer with citations"
ASK=$(jq -n --arg key "$KEY" --arg q "What does a vector database store and how does it rank neighbours?" '{apiKey:$key,question:$q,topK:3}')
[ "$(post /v1/ask "$ASK")" = "200" ] || fail "ask must be 200"
[ "$(J '.answer | length')" -gt 0 ] || fail "answer is empty"
case "$(J .answer)" in
  *Grounded*) ;;
  *) fail "answer is not grounded: $(J .answer)" ;;
esac
[ "$(J '.citations | length')" -eq 3 ] || fail "ask must return three citations"
[ "$(J .promptTokens)" -gt 0 ] || fail "prompt tokens missing"
[ "$(J .completionTokens)" -gt 0 ] || fail "completion tokens missing"

say "model mock saw the calls"
MOCK=$(curl -sS http://localhost:9099/stats)
[ "$(printf '%s' "$MOCK" | jq -r .embedCalls)" -ge 2 ] || fail "embeddings were not called"
[ "$(printf '%s' "$MOCK" | jq -r .chatCalls)" -ge 1 ] || fail "chat was not called"

say "letters: space created and document flagged"
FOUND_WELCOME=0
FOUND_FLAG=0
for _ in $(seq 1 60); do
  mail_api '/api/v1/messages?limit=50' > "$MAIL"
  FOUND_WELCOME=$(jq -r '[.messages[] | select(.Subject | startswith("Knowledge space created"))] | length' "$MAIL")
  FOUND_FLAG=$(jq -r '[.messages[] | select(.Subject | startswith("Document flagged"))] | length' "$MAIL")
  [ "$FOUND_WELCOME" -ge 1 ] && [ "$FOUND_FLAG" -ge 1 ] && break
  sleep 0.5
done
[ "$FOUND_WELCOME" -ge 1 ] || fail "welcome letter missing"
[ "$FOUND_FLAG" -ge 1 ] || fail "flag letter missing"

say "PASS: spaces, chunking, embeddings, guard, search, grounded answer, stats"
