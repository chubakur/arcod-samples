// External rail carrier service this system does not own: it answers the
// per-wagon tariff for the route and wagon type, the surcharge basis points
// and a rate reference.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9099);
const stats = { tariffCalls: 0, perWagonTotal: 0, surchargeBpsTotal: 0 };
const ratesPerKm = { boxcar: 100, hopper: 120, tank: 160, platform: 110 };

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
  if (req.method === 'POST' && url.pathname === '/v1/tariff') {
    const body = await readBody(req);
    const routeCode = String(body.routeCode || '').trim();
    const wagonType = String(body.wagonType || '').trim();
    const cargo = String(body.cargo || '').trim();
    const distanceKm = Number(body.distanceKm || 0);
    const wagons = Number(body.wagons || 0);
    const weightTons = Number(body.weightTons || 0);
    if (!routeCode || !cargo || !ratesPerKm[wagonType] || distanceKm < 1 || wagons < 1 || weightTons < 1) {
      return json(res, 400, { error: 'bad_request' });
    }
    stats.tariffCalls += 1;
    const perWagonCents = distanceKm * ratesPerKm[wagonType];
    const surchargeBps = wagonType === 'tank' ? 800 : 400;
    stats.perWagonTotal += perWagonCents;
    stats.surchargeBpsTotal += surchargeBps;
    const rateNo = 'R-' + String(stats.tariffCalls).padStart(4, '0');
    return json(res, 200, { perWagonCents, surchargeBps, rateNo });
  }
  return json(res, 404, { error: 'not_found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('railcarrier mock on ' + PORT);
});
