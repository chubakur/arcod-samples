// A tiny ERP standing in for the material-reservation service. It is a real
// HTTP dependency: the work order is refused when this mock says no.
import http from 'node:http';
import { randomUUID } from 'node:crypto';

const port = Number(process.argv[2] || 9098);

const server = http.createServer((req, res) => {
  if (req.method === 'GET' && req.url === '/health') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true }));
    return;
  }
  if (req.method === 'POST' && req.url === '/material-issue') {
    const chunks = [];
    req.on('data', (chunk) => chunks.push(chunk));
    req.on('end', () => {
      let body = {};
      try {
        body = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
      } catch (error) {
        res.writeHead(400, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'InvalidJson' }));
        return;
      }
      if (!body.sku || !Number(body.qty)) {
        res.writeHead(422, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'InvalidMaterial', sku: body.sku || '' }));
        return;
      }
      res.writeHead(201, { 'content-type': 'application/json' });
      res.end(JSON.stringify({
        reservation: 'MAT-' + randomUUID().slice(0, 8).toUpperCase(),
        status: 'reserved',
        sku: body.sku,
        qty: Number(body.qty),
      }));
    });
    return;
  }
  res.writeHead(404, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ error: 'NotFound' }));
});

server.listen(port, '127.0.0.1', () => {
  console.log('erp mock listening on ' + port);
});
