// The pharmaceutical manufacturer service this system does not own. It
// verifies a batch by marking code (FAKE batches are rejected) and answers RMA
// requests (opened packs are not returnable).
import http from 'node:http';

const PORT = Number(process.argv[2] || 9096);
const stats = { verifyCalls: 0, rebateCents: 0, rmaCalls: 0, creditCents: 0 };

function readBody(req) {
  return new Promise((resolve) => {
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; });
    req.on('end', () => {
      try { resolve(JSON.parse(raw || '{}')); } catch { resolve({}); }
    });
  });
}
function json(res, code, body) {
  res.writeHead(code, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body));
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', 'http://localhost');
  if (req.method === 'GET' && url.pathname === '/health') return json(res, 200, { ok: true });
  if (req.method === 'GET' && url.pathname === '/stats') return json(res, 200, stats);
  if (req.method === 'POST' && url.pathname === '/v1/verify-batch') {
    const body = await readBody(req);
    const sku = String(body.sku || '').trim();
    const batchNo = String(body.batchNo || '').trim().toUpperCase();
    const markingCode = String(body.markingCode || '').trim();
    const quantity = Number(body.quantity || 0);
    if (!sku || !batchNo || !markingCode || quantity < 1) return json(res, 400, { error: 'bad_request' });
    stats.verifyCalls += 1;
    const authentic = !batchNo.startsWith('FAKE');
    const rebateCents = authentic ? 25 * quantity : 0;
    const verifyNo = authentic ? 'V-' + String(stats.verifyCalls).padStart(4, '0') : '';
    stats.rebateCents += rebateCents;
    return json(res, 200, { authentic, rebateCents, verifyNo });
  }
  if (req.method === 'POST' && url.pathname === '/v1/rma') {
    const body = await readBody(req);
    const sku = String(body.sku || '').trim();
    const batchNo = String(body.batchNo || '').trim();
    const markingCode = String(body.markingCode || '').trim();
    const quantity = Number(body.quantity || 0);
    const reason = String(body.reason || '').trim();
    if (!sku || !batchNo || !markingCode || quantity < 1 || !reason) return json(res, 400, { error: 'bad_request' });
    stats.rmaCalls += 1;
    const approved = reason !== 'opened';
    const creditCents = approved ? 60 * quantity : 0;
    const rmaNo = approved ? 'RMA-' + String(stats.rmaCalls).padStart(4, '0') : '';
    stats.creditCents += creditCents;
    return json(res, 200, { approved, creditCents, rmaNo });
  }
  return json(res, 404, { error: 'not_found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('manufacturer mock on ' + PORT);
});
