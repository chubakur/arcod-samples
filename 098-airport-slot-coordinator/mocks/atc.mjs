// The air traffic control slot confirmation service this system does not own.
// It confirms a runway and a per-slot fee for accepted requests.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9094);
const stats = { calls: 0, byAirport: {}, totalSlots: 0 };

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
  if (req.method === 'POST' && url.pathname === '/v1/confirm') {
    const body = await readBody(req);
    const airport = String(body.airportCode || '').toUpperCase();
    const hour = Number(body.hour || 0);
    const slots = Number(body.slots || 0);
    if (!airport || slots < 1) return json(res, 400, { error: 'bad_request' });
    stats.calls += 1;
    stats.byAirport[airport] = (stats.byAirport[airport] || 0) + 1;
    stats.totalSlots += slots;
    const runway = hour % 2 === 0 ? '09L' : '27R';
    const hh = String(hour).padStart(2, '0');
    const slotCode = 'S26-' + airport + '-' + hh + '-' + String(slots);
    return json(res, 200, {
      runway,
      confirmedSlots: slots,
      slotCode,
      chargeCents: slots * 120,
    });
  }
  return json(res, 404, { error: 'not_found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('slot atc mock on ' + PORT);
});
