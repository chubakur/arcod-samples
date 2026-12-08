// A stand-in for the customs authority. It answers 503 once for a "Flaky"
// importer so the queue retry path is visible, rejects "Reject", and clears
// everything else with an entry number.
import http from 'node:http';

const port = Number(process.argv[2] || 9098);
const attempts = new Map();
let serial = 4100;

const server = http.createServer((req, res) => {
  if (req.method === 'GET' && req.url === '/health') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true }));
    return;
  }
  if (req.method !== 'POST' || req.url !== '/submit') {
    res.writeHead(404, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: 'not found' }));
    return;
  }
  const chunks = [];
  req.on('data', (chunk) => chunks.push(chunk));
  req.on('end', () => {
    let body = {};
    try {
      body = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    } catch {
      res.writeHead(400, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'invalid json' }));
      return;
    }
    const id = String(body.declarationId || '');
    const importer = String(body.importer || '');
    const count = (attempts.get(id) || 0) + 1;
    attempts.set(id, count);
    console.log(JSON.stringify({ id, importer, attempt: count, duty: body.dutyCents }));

    if (importer.includes('Flaky') && count === 1) {
      res.writeHead(503, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'authority busy' }));
      return;
    }
    if (importer.includes('Reject')) {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ status: 'rejected', reason: 'certificate of origin missing' }));
      return;
    }
    serial += 1;
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ status: 'cleared', entryNumber: 'ENT-' + serial, reason: '' }));
  });
});

server.listen(port, '0.0.0.0', () => {
  console.log('customs mock on ' + port);
});
