// A tiny roaming hub (OCPI-ish). ROAM-ANN and ROAM-BEN are known drivers;
// ROAM-NO is refused with 403 so the door's declared Forbidden is observable.
import http from 'node:http';

const port = Number(process.argv[2] || 9098);
const drivers = {
  'ROAM-ANN': { driverId: 'drv-ann', driverEmail: 'ann@example.com' },
  'ROAM-BEN': { driverId: 'drv-ben', driverEmail: 'ben@example.com' },
};
const stats = { authorize: 0, denied: 0 };

function send(res, status, body) {
  const text = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(text) });
  res.end(text);
}

function readJson(req) {
  return new Promise((resolve) => {
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; });
    req.on('end', () => {
      try { resolve(raw ? JSON.parse(raw) : {}); } catch { resolve({}); }
    });
  });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', 'http://mock');
  if (req.method === 'GET' && url.pathname === '/health') return send(res, 200, { ok: true });
  if (req.method === 'GET' && url.pathname === '/stats') return send(res, 200, stats);
  if (req.method === 'POST' && url.pathname === '/authorize') {
    const body = await readJson(req);
    stats.authorize += 1;
    const token = String(body.driverToken || '');
    const driver = drivers[token];
    if (!driver) {
      stats.denied += 1;
      return send(res, 403, { error: 'driver_not_authorized', token });
    }
    return send(res, 200, { allowed: true, ...driver });
  }
  return send(res, 404, { error: 'not_found' });
});

server.listen(port, '0.0.0.0', () => console.log('roaming mock on ' + port));
