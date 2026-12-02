// A pager stand-in on the host: records every page and answers the health
// probe. The service reaches it through host.docker.internal, so the wire is
// a real HTTP call, not a function call.
import { createServer } from 'node:http';

const pages = [];
const server = createServer((req, res) => {
  const url = String(req.url || '');
  if (req.method === 'GET' && url === '/healthz') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true }));
    return;
  }
  if (req.method === 'GET' && url === '/pages') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ pages }));
    return;
  }
  if (req.method === 'POST' && url === '/page') {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      let parsed = {};
      try { parsed = JSON.parse(body); } catch { parsed = { raw: body }; }
      pages.push({ at: new Date().toISOString(), ...parsed });
      res.writeHead(202, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ ok: true, page: pages.length }));
    });
    return;
  }
  res.writeHead(404, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ error: 'not found' }));
});

const port = Number(process.env.PAGER_PORT || 9098);
server.listen(port, '0.0.0.0', () => console.log('pager mock on ' + port));
