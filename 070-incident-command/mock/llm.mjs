// An OpenAI-compatible stand-in: chat answers a draft, embeddings answer a
// deterministic lexical vector. The same dimension the binding declares (8) is
// what the vectors carry, so the runtime check passes.
import { createServer } from 'node:http';

const DIM = Number(process.env.LLM_EMBED_DIM || 8);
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
  const tokens = String(text || '').toLowerCase().split(TOKEN).filter(Boolean);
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
  const url = String(req.url || '');
  if (req.method === 'GET' && url === '/healthz') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true, dim: DIM }));
    return;
  }
  if (req.method !== 'POST') {
    res.writeHead(404, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: { message: 'not found' } }));
    return;
  }
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    let payload = {};
    try { payload = JSON.parse(body); } catch { payload = {}; }
    if (url.endsWith('/embeddings')) {
      const input = Array.isArray(payload.input) ? payload.input : [payload.input];
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({
        object: 'list',
        model: payload.model || 'arcod-mock',
        data: input.map((text, index) => ({ object: 'embedding', index, embedding: embed(text) })),
        usage: { prompt_tokens: 0, total_tokens: 0 },
      }));
      return;
    }
    if (url.endsWith('/chat/completions')) {
      const messages = Array.isArray(payload.messages) ? payload.messages : [];
      const asked = messages.map((m) => String(m.content || '')).join(' ').slice(0, 120);
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({
        id: 'chatcmpl-mock',
        object: 'chat.completion',
        model: 'arcod-mock',
        choices: [{
          index: 0,
          finish_reason: 'stop',
          message: {
            role: 'assistant',
            content: 'What happened: ' + asked + '\n\nWhat helped: the alert was deduplicated and acknowledged.\n\nAction: add a pre-emptive check before the next release.',
          },
        }],
        usage: { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 },
      }));
      return;
    }
    res.writeHead(404, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: { message: 'not found' } }));
  });
});

const port = Number(process.env.LLM_PORT || 9099);
server.listen(port, '0.0.0.0', () => console.log('llm mock on ' + port + ' (dim ' + DIM + ')'));
