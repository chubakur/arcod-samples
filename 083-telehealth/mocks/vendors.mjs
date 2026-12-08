// The two vendors this system does not own: an insurer (eligibility and claim
// adjudication) and a video room vendor. One process, three routes, counters
// for the smoke. Nothing here talks to Arcod; the generated services call it
// over HTTP exactly as they would call a real vendor.
import http from 'node:http';

const PORT = Number(process.argv[2] || 9099);
const stats = { eligibility: 0, claims: 0, rooms: 0 };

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
  if (req.method === 'POST' && url.pathname === '/eligibility') {
    stats.eligibility += 1;
    const body = await readBody(req);
    const memberId = String(body.memberId || '');
    if (!memberId.startsWith('M-') || memberId === 'M-DENY') {
      return json(res, 200, {
        eligible: 0,
        copayCents: 0,
        note: 'member not active in the plan',
      });
    }
    const copay = String(body.plan || '') === 'gold' ? 2500 : 4000;
    return json(res, 200, {
      eligible: 1,
      copayCents: copay,
      note: 'active ' + String(body.plan || 'basic') + ' plan',
    });
  }
  if (req.method === 'POST' && url.pathname === '/claims') {
    stats.claims += 1;
    const body = await readBody(req);
    const amount = Number(body.amountCents || 0);
    const patient = Math.min(1500, amount);
    return json(res, 200, {
      claimRef: 'CLM-' + String(body.claimId || '').slice(-6).toUpperCase(),
      approvedCents: Math.max(0, amount - patient),
      patientCents: patient,
      note: 'adjudicated by the mock insurer',
    });
  }
  if (req.method === 'POST' && url.pathname === '/rooms') {
    stats.rooms += 1;
    const body = await readBody(req);
    const id = String(body.appointmentId || '');
    return json(res, 200, {
      roomId: 'room-' + id.slice(-8),
      roomUrl: 'https://video.telehealth.test/room/' + id,
    });
  }
  return json(res, 404, { error: 'not found' });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log('vendor mock on ' + PORT);
});
