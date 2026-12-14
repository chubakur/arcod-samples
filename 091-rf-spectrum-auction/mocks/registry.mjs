// A stand-in for the national radio register. It serves incumbent station
// assignments for a region and records awarded licences. The container is
// declared in compose.override.yml, so the Node service reaches it by name on
// the compose network as http://registry:9095.
import http from 'node:http';

const port = Number(process.argv[2] || 9095);
const stations = [
  { callsign: 'NORD-1', region: 'north', blockCode: '475-477', lowMhz: 475, highMhz: 477 },
  { callsign: 'SOUTH-1', region: 'south', blockCode: '700-706', lowMhz: 700, highMhz: 706 },
];
const licenses = [];

const server = http.createServer(async (req, res) => {
  const send = (code, body) => {
    res.writeHead(code, { 'content-type': 'application/json' });
    res.end(JSON.stringify(body));
  };
  if (req.method === 'GET' && req.url === '/healthz') return send(200, { ok: true });
  if (req.method === 'GET' && req.url === '/v1/stations') return send(200, { stations });
  if (req.method === 'GET' && req.url === '/v1/licenses') return send(200, { licenses });
  if (req.method === 'POST' && req.url === '/v1/stations') {
    let raw = '';
    for await (const chunk of req) raw += chunk;
    let body = {};
    try { body = JSON.parse(raw || '{}'); } catch { return send(400, { region: '', stations: [] }); }
    const region = String(body.region || '').toLowerCase();
    return send(200, { region, stations: stations.filter((s) => s.region === region) });
  }
  if (req.method === 'POST' && req.url === '/v1/licenses') {
    let raw = '';
    for await (const chunk of req) raw += chunk;
    let body = {};
    try { body = JSON.parse(raw || '{}'); } catch { return send(400, { accepted: false, reference: '', reason: 'bad json' }); }
    const auctionId = String(body.auctionId || '');
    const lotId = String(body.lotId || '');
    const blockCode = String(body.blockCode || '');
    const holder = String(body.holder || '');
    const lowMhz = Number(body.lowMhz || 0);
    const highMhz = Number(body.highMhz || 0);
    if (!auctionId || !lotId || !blockCode || !holder || !(highMhz > lowMhz)) {
      return send(400, { accepted: false, reference: '', reason: 'missing licence fields' });
    }
    const clash = licenses.some((l) => l.lotId === lotId);
    if (clash) return send(409, { accepted: false, reference: '', reason: 'lot already registered' });
    const reference = 'REG-' + (licenses.length + 1);
    licenses.push({ auctionId, lotId, blockCode, holder, lowMhz, highMhz, reference, at: new Date().toISOString() });
    return send(201, { accepted: true, reference, reason: '' });
  }
  send(404, { accepted: false, reference: '', reason: 'not found' });
});

server.listen(port, '0.0.0.0', () => {
  process.stdout.write('registry mock on ' + port + String.fromCharCode(10));
});
