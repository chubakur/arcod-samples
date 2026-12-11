// The customs gateway this system does not own: it screens an HS code and
// answers a decision, a reference and the duty. One code is denied on purpose
// (9999), so a hold travels the same route as a release.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9093);
const stats = { calls: 0, released: 0, held: 0, dutyCents: 0 };

function readBody(req) {
  return new Promise((resolve) => {
    let text = '';
    req.on('data', (chunk) => { text += chunk; });
    req.on('end', () => {
      try { resolve(text ? JSON.parse(text) : {}); } catch { resolve({}); }
    });
  });
}

function json(res, code, body) {
  res.writeHead(code, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body));
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', 'http://localhost');
  if (req.method === 'GET' && url.pathname === '/health') {
    return json(res, 200, { ok: true });
  }
  if (req.method === 'GET' && url.pathname === '/stats') {
    return json(res, 200, stats);
  }
  if (req.method === 'POST' && url.pathname === '/v1/screen') {
    const body = await readBody(req);
    const code = String(body.code || '');
    if (!code) return json(res, 400, { released: false, reference: '', dutyRateBp: 0 });
    stats.calls += 1;
    const reference = 'CUS-' + String(stats.calls).padStart(4, '0');
    if (code.startsWith('TGHU')) {
      stats.held += 1;
      return json(res, 200, { released: false, reference, dutyRateBp: 0 });
    }
    const duty = Math.round(Number(body.valueCents || 0) * 0.05);
    stats.released += 1;
    stats.dutyCents += duty;
    return json(res, 200, { released: true, reference, dutyRateBp: 500 });
  }
  return json(res, 404, { error: 'not found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('customs mock on ' + PORT);
});
