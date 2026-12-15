import http from 'node:http';

const port = Number(process.argv[2] || 9099);
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => { body += chunk; });
  req.on('end', () => {
    const url = new URL(req.url || '/', 'http://localhost');
    const send = (code, payload) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(payload));
    };
    if (url.pathname === '/healthz') return send(200, { ok: true });
    return send(200, {
      method: req.method,
      path: url.pathname,
      query: Object.fromEntries(url.searchParams),
      tenant: String(req.headers['x-tenant'] || ''),
      echo: body,
    });
  });
});
server.listen(port, '0.0.0.0', () => console.log('mock upstream on :' + port));
