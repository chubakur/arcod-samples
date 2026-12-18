// External route desk service this system does not own: it answers a fuel
// index and a toll for the destination zone (NOR charges a bridge toll).
import http from 'node:http';

const PORT = Number(process.argv[2] || 9097);
const stats = { quoteCalls: 0, fuelPermilleTotal: 0, tollCentsTotal: 0 };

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
    const originZone = String(body.originZone || '').trim();
    const destZone = String(body.destZone || '').trim();
    const distanceKm = Number(body.distanceKm || 0);
    const weightKg = Number(body.weightKg || 0);
    if (!originZone || !destZone || distanceKm < 1 || weightKg < 1) return json(res, 400, { error: 'bad_request' });
    stats.quoteCalls += 1;
    const fuelPermille = weightKg > 40 ? 170 : 150;
    const tollCents = destZone === 'NOR' ? 250 : 0;
    stats.fuelPermilleTotal += fuelPermille;
    stats.tollCentsTotal += tollCents;
    const quoteNo = 'Q-' + String(stats.quoteCalls).padStart(4, '0');
    return json(res, 200, { fuelPermille, tollCents, quoteNo });
  }
  return json(res, 404, { error: 'not_found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('routedeske mock on ' + PORT);
});
