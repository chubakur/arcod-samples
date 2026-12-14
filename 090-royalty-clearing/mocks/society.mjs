// A stand-in for the collection society. It accepts one period report and
// keeps the reference in memory; the smoke asks it what it received. The
// container is declared in compose.override.yml, so the service reaches it by
// name on the compose network instead of host.docker.internal.
import http from 'node:http';

const port = Number(process.argv[2] || 9096);
const reports = [];

const server = http.createServer(async (req, res) => {
  const send = (code, body) => {
    res.writeHead(code, { 'content-type': 'application/json' });
    res.end(JSON.stringify(body));
  };
  if (req.method === 'GET' && req.url === '/healthz') return send(200, { ok: true });
  if (req.method === 'GET' && req.url === '/v1/reports') return send(200, { reports });
  if (req.method === 'POST' && req.url === '/v1/reports') {
    let raw = '';
    for await (const chunk of req) raw += chunk;
    let body = {};
    try { body = JSON.parse(raw || '{}'); } catch { return send(400, { accepted: false, reason: 'bad json' }); }
    const period = String(body.period || '');
    const totalCents = Number(body.totalCents || 0);
    if (!/^[0-9]{4}-(0[1-9]|1[0-2])$/.test(period) || totalCents < 0) {
      return send(400, { accepted: false, reference: '', reason: 'period and totalCents are required' });
    }
    const reference = 'PRO-' + period + '-' + (reports.length + 1);
    reports.push({
      period,
      totalCents,
      statementCount: Number(body.statementCount || 0),
      submittedReference: String(body.reference || ''),
      reference,
      at: new Date().toISOString(),
    });
    return send(201, { accepted: true, reference, reason: '' });
  }
  send(404, { accepted: false, reference: '', reason: 'not found' });
});

server.listen(port, '0.0.0.0', () => {
  process.stdout.write('society mock on ' + port + String.fromCharCode(10));
});
