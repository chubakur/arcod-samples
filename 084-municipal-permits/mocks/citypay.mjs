// A tiny CityPay mock: the first invoice for an application answers 503 so the
// Python job's retry is observable, the second opens the invoice; a charge is
// captured for a known reference.
import http from 'node:http';

const port = Number(process.argv[2] || 9099);
const invoices = new Map();
const charges = new Map();
const stats = { invoices: 0, failedInvoices: 0, charges: 0 };

function send(res, status, body) {
  const text = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(text) });
  res.end(text);
}

function readJson(req) {
  return new Promise((resolve) => {
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; });
    req.on('end', () => {
      try { resolve(raw ? JSON.parse(raw) : {}); } catch { resolve({}); }
    });
  });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', 'http://mock');
  if (req.method === 'GET' && url.pathname === '/health') return send(res, 200, { ok: true });
  if (req.method === 'GET' && url.pathname === '/stats') {
    return send(res, 200, { ...stats, open: invoices.size, captured: charges.size });
  }
  if (req.method === 'POST' && url.pathname === '/invoices') {
    const body = await readJson(req);
    const applicationId = String(body.applicationId || '');
    const amountCents = Number(body.amountCents || 0);
    if (!applicationId || amountCents <= 0) return send(res, 400, { error: 'invalid' });
    stats.invoices += 1;
    if (!invoices.has(applicationId)) {
      invoices.set(applicationId, { attempts: 0, reference: '', amountCents });
      stats.failedInvoices += 1;
      return send(res, 503, { error: 'gateway_busy', retryAfter: 0 });
    }
    const entry = invoices.get(applicationId);
    entry.attempts += 1;
    if (!entry.reference) {
      entry.reference = 'INV-' + applicationId.replace(/-/g, '').slice(0, 10).toUpperCase();
    }
    return send(res, 201, { reference: entry.reference, status: 'open', amountCents });
  }
  if (req.method === 'POST' && url.pathname === '/charges') {
    const body = await readJson(req);
    const reference = String(body.reference || '');
    const amountCents = Number(body.amountCents || 0);
    const known = [...invoices.values()].find((entry) => entry.reference === reference);
    if (!known) return send(res, 402, { error: 'unknown_reference' });
    if (known.amountCents !== amountCents) return send(res, 402, { error: 'amount_mismatch' });
    stats.charges += 1;
    const receipt = 'RCPT-' + reference.replace(/^INV-/, '');
    charges.set(reference, receipt);
    return send(res, 200, { status: 'captured', receipt, amountCents });
  }
  return send(res, 404, { error: 'not_found' });
});

server.listen(port, '0.0.0.0', () => console.log('citypay mock on ' + port));
