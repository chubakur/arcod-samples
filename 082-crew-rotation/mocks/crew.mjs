// The crew desk is the external system: it owns the pairings and the roster
// acknowledgement. Two bases, so a clean rotation and a broken one can exist in
// one run.
import http from 'node:http';

const port = Number(process.argv[2] || 9099);
let acks = 0;

function legsFor(base, date) {
  if (base === 'SVO') {
    return [
      { flightNo: 'SU-210', from: 'SVO', to: 'LED', depAt: date + 'T07:00:00.000Z', arrAt: date + 'T08:20:00.000Z', blockMinutes: 80 },
      { flightNo: 'SU-211', from: 'LED', to: 'SVO', depAt: date + 'T09:10:00.000Z', arrAt: date + 'T10:30:00.000Z', blockMinutes: 80 },
      { flightNo: 'SU-240', from: 'SVO', to: 'KZN', depAt: date + 'T20:30:00.000Z', arrAt: date + 'T22:10:00.000Z', blockMinutes: 100 },
    ];
  }
  if (base === 'LED') {
    return [
      { flightNo: 'SU-30', from: 'LED', to: 'AER', depAt: date + 'T07:00:00.000Z', arrAt: date + 'T08:30:00.000Z', blockMinutes: 90 },
      { flightNo: 'SU-31', from: 'AER', to: 'LED', depAt: date + 'T09:30:00.000Z', arrAt: date + 'T11:00:00.000Z', blockMinutes: 90 },
    ];
  }
  return [];
}

function json(res, status, body) {
  const text = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(text) });
  res.end(text);
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://crew-desk');
  if (url.pathname === '/health') return json(res, 200, { ok: true });
  if (url.pathname === '/pairings' && req.method === 'GET') {
    const base = String(url.searchParams.get('base') || '').toUpperCase();
    const date = String(url.searchParams.get('date') || '');
    const legs = legsFor(base, date);
    if (legs.length === 0) return json(res, 404, { error: 'no pairing for ' + base });
    console.log(JSON.stringify({ request: 'pairing', base, date, legs: legs.length }));
    return json(res, 200, { pairingId: 'PAIR-' + base + '-' + legs.length, legsJson: JSON.stringify(legs) });
  }
  if (url.pathname === '/roster' && req.method === 'POST') {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      let parsed = {};
      try { parsed = JSON.parse(body || '{}'); } catch (err) { parsed = {}; }
      acks += 1;
      console.log(JSON.stringify({ request: 'roster', code: parsed.code, crew: parsed.crewJson, ack: acks }));
      json(res, 200, { ack: 'ACK-' + acks });
    });
    return;
  }
  json(res, 404, { error: 'not found' });
});

server.listen(port, '127.0.0.1', () => {
  console.log('crew desk mock on ' + port);
});
