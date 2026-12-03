// A stand-in for a breach-list API: it answers one number and nothing else.
// The Python consumer calls it over the same endpoint binding a vendor would
// use, so the smoke proves the wire without a vendor account.
import { createServer } from 'node:http';

const PORT = Number(process.env.PORT || 9095);

const server = createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (url.pathname === '/healthz') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true }));
    return;
  }
  const match = url.pathname.match(/^\/v1\/check\/(.+)$/);
  if (!match) {
    res.writeHead(404, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ error: 'NotFound' }));
    return;
  }
  const email = decodeURIComponent(match[1]).toLowerCase();
  // An address that contains "leak" is in two breaches; everyone else is clean.
  const breaches = email.includes('leak') ? 2 : 0;
  res.writeHead(200, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ email, breaches }));
});

server.listen(PORT, () => console.log('leak mock on ' + PORT));
