// External insurer service this system does not own: it answers risk basis
// points, a per-day rate and a base premium for the loan request.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9098);
const stats = { quoteCalls: 0, riskBpsTotal: 0 };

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
  if (req.method === 'POST' && url.pathname === '/v1/quote') {
    const body = await readBody(req);
    const artifactCode = String(body.artifactCode || '').trim();
    const destinationCity = String(body.destinationCity || '').trim();
    const valueCents = Number(body.valueCents || 0);
    const days = Number(body.days || 0);
    const distanceKm = Number(body.distanceKm || 0);
    if (!artifactCode || !destinationCity || valueCents < 1 || days < 1 || distanceKm < 1) {
      return json(res, 400, { error: 'bad_request' });
    }
    stats.quoteCalls += 1;
    const fragile = body.fragile === true;
    const riskBps = fragile ? 900 : 400;
    const perDayCents = fragile ? 40 : 25;
    const baseCents = 1500;
    stats.riskBpsTotal += riskBps;
    const quoteNo = 'U-' + String(stats.quoteCalls).padStart(4, '0');
    return json(res, 200, { riskBps, perDayCents, baseCents, quoteNo });
  }
  return json(res, 404, { error: 'not_found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('insurer mock on ' + PORT);
});
