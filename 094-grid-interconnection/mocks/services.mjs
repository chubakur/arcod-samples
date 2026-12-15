import http from 'node:http';

const calls = [];

function readBody(req) {
  return new Promise((resolve) => {
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; });
    req.on('end', () => {
      try { resolve(JSON.parse(raw || '{}')); } catch { resolve({}); }
    });
  });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const send = (code, body) => {
    res.writeHead(code, { 'content-type': 'application/json' });
    res.end(JSON.stringify(body));
  };
  if (req.method === 'GET' && url.pathname === '/healthz') return send(200, { ok: true });
  if (req.method === 'GET' && url.pathname === '/v1/log') return send(200, { calls });
  if (req.method === 'POST' && url.pathname === '/v1/approve') {
    const body = await readBody(req);
    calls.push({
      kind: 'approve',
      studyId: body.studyId,
      substation: body.substation,
      totalMw: body.totalMw,
      upgradeCostCents: body.upgradeCostCents,
    });
    return send(200, {
      approved: true,
      reference: 'ISO-' + String(body.studyId || '').slice(0, 8),
      reason: '',
    });
  }
  return send(404, { error: 'not_found' });
});

const port = Number(process.argv[2] || 9097);
server.listen(port, '0.0.0.0', () => {
  console.log('services mock listening on ' + port);
});
