// Deterministic OpenAI-compatible endpoint for the smoke: /v1/embeddings
// answers with a lexical vector of the declared width, /v1/chat/completions
// returns a grounded answer built from the numbered sources in the prompt.
// No model is rented and no network is needed; the smoke checks the seam, not
// a vendor.
import { createServer } from 'node:http';

const DIM = Number(process.env.LLM_EMBED_DIM || 16);
const PORT = Number(process.env.MOCK_PORT || 9099);
const TOKEN = /[^\p{L}\p{N}]+/gu;
const stats = { embedCalls: 0, chatCalls: 0, embedTexts: 0 };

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

function chat(messages, system) {
  const user = messages.filter((m) => m && m.role === 'user').map((m) => String(m.content || '')).join('\n');
  const sources = user.split('\n').filter((line) => /^\[\d+\] /.test(line));
  const question = (user.split('\n')[0] || '').replace(/^Question:\s*/i, '').slice(0, 160);
  if (sources.length === 0) {
    return 'I could not find sources for this question.';
  }
  const quoted = sources.slice(0, 2).map((line) => line.replace(/^\[(\d+)\]\s*/, '[$1] ').slice(0, 140));
  return 'Grounded answer to "' + question + '": ' + quoted.join(' / ')
    + ' [1]' + (sources.length > 1 ? ' [2]' : '');
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = '';
    req.on('data', (chunk) => { data += chunk; });
    req.on('end', () => {
      try { resolve(data ? JSON.parse(data) : {}); } catch (error) { reject(error); }
    });
    req.on('error', reject);
  });
}

function json(res, status, value) {
  const body = JSON.stringify(value);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
  res.end(body);
}

const server = createServer(async (req, res) => {
  if (req.method === 'GET' && req.url === '/healthz') return json(res, 200, { ok: true, dim: DIM });
  if (req.method === 'GET' && req.url === '/stats') return json(res, 200, stats);
  if (req.method !== 'POST') return json(res, 404, { error: { message: 'not found' } });

  let body;
  try { body = await readBody(req); } catch (error) { return json(res, 400, { error: { message: 'bad json' } }); }

  if (String(req.url).endsWith('/embeddings')) {
    const input = Array.isArray(body.input) ? body.input : [body.input];
    stats.embedCalls += 1;
    stats.embedTexts += input.length;
    return json(res, 200, {
      object: 'list',
      model: body.model || 'arcod-mock',
      data: input.map((text, index) => ({ object: 'embedding', index, embedding: embed(text) })),
      usage: { prompt_tokens: 0, total_tokens: 0 },
    });
  }

  if (String(req.url).endsWith('/chat/completions')) {
    const messages = Array.isArray(body.messages) ? body.messages : [];
    const system = typeof body.system === 'string' ? body.system : '';
    const reply = chat(messages, system);
    stats.chatCalls += 1;
    return json(res, 200, {
      id: 'chatcmpl-kb-' + stats.chatCalls,
      object: 'chat.completion',
      model: body.model || 'arcod-mock',
      choices: [{ index: 0, message: { role: 'assistant', content: reply }, finish_reason: 'stop' }],
      usage: { prompt_tokens: 120, completion_tokens: 24, total_tokens: 144 },
    });
  }

  return json(res, 404, { error: { message: 'not found' } });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('knowledge-hub mock on ' + PORT + ' (dim ' + DIM + ')');
});
