// The grid operator this system does not own: it accepts the imbalance report
// of a settled hour and answers a reference. One process, three routes, a
// counter the smoke reads. Nothing here talks to Arcod.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9098);
const stats = { calls: 0, wh: 0, cents: 0, refs: [] };

function readBody(req) {
  return new Promise((resolve) => {
    let text = '';
    req.on('data', (chunk) => { text += chunk; });
    req.on('end', () => {
      try { resolve(text ? JSON.parse(text) : {}); } catch { resolve({}); }
    });
  });
}

function json(res, code, body) {
  res.writeHead(code, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body));
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', 'http://localhost');
  if (req.method === 'GET' && url.pathname === '/health') {
    return json(res, 200, { ok: true });
  }
  if (req.method === 'GET' && url.pathname === '/stats') {
    return json(res, 200, stats);
  }
  if (req.method === 'POST' && url.pathname === '/imbalance') {
    const body = await readBody(req);
    if (!body.windowId) return json(res, 400, { accepted: false, reference: '' });
    if (body.imbalanceWh === 0) return json(res, 200, { accepted: false, reference: '' });
    stats.calls += 1;
    stats.wh += Number(body.imbalanceWh || 0);
    stats.cents += Number(body.amountCents || 0);
    const reference = 'GRID-' + String(stats.calls).padStart(4, '0');
    stats.refs.push(reference);
    return json(res, 200, { accepted: true, reference });
  }
  return json(res, 404, { error: 'not found' });
});

server.listen(PORT, '127.0.0.1', () => {
  console.log('grid mock on ' + PORT);
});
