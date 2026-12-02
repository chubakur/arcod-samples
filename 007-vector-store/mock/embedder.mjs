// A stand-in for POST /v1/embeddings on an OpenAI-compatible endpoint.
//
// The smoke has to prove the seam (spec -> io.embed -> the store), not rent a
// GPU: this answers the same wire shape a real model does, with a deterministic
// lexical vector. Tokens and character trigrams land in dim buckets with signed
// accumulation, so texts that share words really do score higher — the ranking
// assertions in the smoke mean something.
import { createServer } from 'node:http';

const DIM = Number(process.env.LLM_EMBED_DIM || 16);
const TOKEN = /[^\p{L}\p{N}]+/gu;

function hash(text) {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i += 1) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h >>> 0;
}

function embed(text) {
  const out = new Array(DIM).fill(0);
  const tokens = String(text == null ? '' : text).toLowerCase().split(TOKEN).filter(Boolean);
  const grams = [];
  for (const token of tokens) {
    const padded = '^' + token + '$';
    for (let i = 0; i + 3 <= padded.length; i += 1) grams.push(padded.slice(i, i + 3));
  }
  const tf = new Map();
  for (const item of tokens.concat(grams)) tf.set(item, (tf.get(item) || 0) + 1);
  for (const [item, count] of tf) {
    out[hash(item) % DIM] += (hash('#' + item) % 2 === 0 ? 1 : -1) * (1 + Math.log(count));
  }
  let norm = 0;
  for (const value of out) norm += value * value;
  norm = Math.sqrt(norm);
  return norm > 0 ? out.map((value) => value / norm) : out;
}

const server = createServer((req, res) => {
  if (req.method === 'GET' && req.url === '/healthz') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true, dim: DIM }));
    return;
  }
  if (req.method !== 'POST' || !String(req.url).endsWith('/embeddings')) {
    res.writeHead(404, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: { message: 'not found' } }));
    return;
  }
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    let payload;
    try {
      payload = JSON.parse(body);
    } catch {
      res.writeHead(400, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'bad json' } }));
      return;
    }
    const input = Array.isArray(payload.input) ? payload.input : [payload.input];
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({
      object: 'list',
      model: payload.model || 'arcod-mock',
      data: input.map((text, index) => ({ object: 'embedding', index, embedding: embed(text) })),
      usage: { prompt_tokens: 0, total_tokens: 0 },
    }));
  });
});

const port = Number(process.env.MOCK_PORT || 9098);
server.listen(port, '0.0.0.0', () => {
  console.log('embedding mock on ' + port + ' (dim ' + DIM + ')');
});
