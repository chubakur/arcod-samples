// The landfill gate service this system does not own. It issues a disposal
// ticket, a gate assignment and an eco levy for accepted weight.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9095);
const stats = { calls: 0, bySite: {}, totalKg: 0 };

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
  if (req.method === 'POST' && url.pathname === '/v1/ticket') {
    const body = await readBody(req);
    const site = String(body.siteCode || '').toUpperCase();
    const wasteClass = String(body.wasteClass || '').toUpperCase();
    const acceptedKg = Number(body.acceptedKg || 0);
    if (!site || !wasteClass || acceptedKg < 1) return json(res, 400, { error: 'bad_request' });
    stats.calls += 1;
    stats.bySite[site] = (stats.bySite[site] || 0) + 1;
    stats.totalKg += acceptedKg;
    const ticketNo = 'T-' + site + '-' + String(stats.calls).padStart(4, '0');
    const gate = stats.calls % 2 === 1 ? 'GATE-1' : 'GATE-2';
    return json(res, 200, {
      ticketNo,
      gate,
      levyCents: acceptedKg * 2,
    });
  }
  return json(res, 404, { error: 'not_found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('landfill gate mock on ' + PORT);
});
