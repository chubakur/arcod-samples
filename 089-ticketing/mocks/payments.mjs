// The acquirer this system does not own. Tokens are fixed in the smoke test:
// "card-ok" approves, "declined" answers a 402 with no charge. A reference is
// the order id the desk generated, so a replay of the same order is visible in
// the stats even though the mock does not deduplicate.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9094);
const stats = { calls: 0, approved: 0, declined: 0, chargedCents: 0 };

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
  if (req.method === 'POST' && url.pathname === '/v1/charge') {
    const body = await readBody(req);
    const amount = Number(body.amountCents || 0);
    const token = String(body.methodToken || '');
    if (!Number.isInteger(amount) || amount <= 0 || !String(body.reference || '')) {
      return json(res, 400, { approved: false, paymentRef: '', reason: 'bad_request' });
    }
    stats.calls += 1;
    if (token === 'declined') {
      stats.declined += 1;
      return json(res, 402, { approved: false, paymentRef: '', reason: 'card_declined' });
    }
    stats.approved += 1;
    stats.chargedCents += amount;
    return json(res, 200, {
      approved: true,
      paymentRef: 'PAY-' + String(stats.approved).padStart(4, '0'),
      reason: '',
    });
  }
  return json(res, 404, { error: 'not found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('payments mock on ' + PORT);
});
