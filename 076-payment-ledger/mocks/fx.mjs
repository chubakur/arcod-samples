// A deterministic FX desk. A normal pair answers a rate; GBP/USD answers
// 503, which is the case the quote body has to catch.
import http from 'node:http';

let calls = 0;
const server = http.createServer((req, res) => {
  if (req.url === '/healthz') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true, calls }));
    return;
  }
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    calls += 1;
    let input = {};
    try { input = JSON.parse(body || '{}'); } catch (error) { input = {}; }
    const pair = String(input.base || '') + '/' + String(input.quote || '');
    if (pair === 'GBP/USD') {
      res.writeHead(503, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'desk closed' }));
      return;
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ pair, rateBps: pair === 'EUR/USD' ? 10850 : 10000 }));
  });
});
server.listen(9097, '0.0.0.0', () => {
  process.stdout.write('fx mock on 9097' + String.fromCharCode(10));
});
