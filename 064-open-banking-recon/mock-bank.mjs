// The bank's transaction-detail API. Arcod rewrites the endpoint localhost to
// host.docker.internal, so this runs on the host during smoke.
import { createServer } from 'node:http';

const server = createServer((req, res) => {
  const url = new URL(req.url, 'http://bank.local');
  if (req.method === 'GET' && url.pathname.startsWith('/v1/tx/')) {
    const externalId = decodeURIComponent(url.pathname.slice('/v1/tx/'.length));
    if (externalId === 'missing') {
      res.writeHead(404, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'NotFound', reason: 'no such transaction' }));
      return;
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ narrative: 'card payment at ACME Supplies, terminal 7', riskScore: 82 }));
    return;
  }
  res.writeHead(404, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ error: 'NotFound', reason: 'unknown route' }));
});
server.listen(9099, '127.0.0.1', () => console.error('bank mock on 9099'));
