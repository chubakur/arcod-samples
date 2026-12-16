// The utility tariff service this system does not own: it answers the energy
// price and escalation for a hall region. Two regions differ on purpose.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9097);
const stats = { calls: 0, byRegion: {} };
const TARIFFS = {
  'eu-north': { centsPerKwh: 18, escalationBp: 250 },
  'eu-west': { centsPerKwh: 22, escalationBp: 400 },
};

function json(res, code, body) {
  res.writeHead(code, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body));
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url || '/', 'http://localhost');
  if (req.method === 'GET' && url.pathname === '/health') {
    return json(res, 200, { ok: true });
  }
  if (req.method === 'GET' && url.pathname === '/stats') {
    return json(res, 200, stats);
  }
  const parts = url.pathname.split('/').filter((part) => part.length > 0);
  if (req.method === 'GET' && parts.length === 3 && parts[0] === 'v1' && parts[1] === 'tariff') {
    const region = parts[2];
    const tariff = TARIFFS[region];
    if (!tariff) return json(res, 404, { error: 'unknown region' });
    stats.calls += 1;
    stats.byRegion[region] = (stats.byRegion[region] || 0) + 1;
    return json(res, 200, tariff);
  }
  return json(res, 404, { error: 'not found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('utility meter mock on ' + PORT);
});
