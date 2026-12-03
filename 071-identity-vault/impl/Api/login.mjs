function loginView(user) {
  return {
    id: user.id,
    email: user.email,
    name: user.name,
    riskScore: Number(user.riskScore || 0),
    status: user.status,
    createdAt: user.createdAt,
    lastLoginAt: user.lastLoginAt || '',
  };
}

export async function login(input, io) {
  const email = String(input.email || '').trim().toLowerCase();
  const password = String(input.password || '');
  const ip = String(input.ip || 'unknown');
  const userAgent = String(input.userAgent || '');
  if (!email || !password) return { error: 'Invalid' };

  const found = await io.find('User', { where: { email }, limit: 1 });
  const user = found.items.length > 0 ? found.items[0] : null;
  if (!user) return { error: 'Unauthorized' };

  const now = new Date().toISOString();
  const good = await io.verify(password, String(user.passwordHash || ''));
  if (!good) {
    await io.insert('LoginEvent', {
      id: await io.new(),
      userId: user.id,
      outcome: 'failed',
      ip,
      risk: Number(user.riskScore || 0),
      at: now,
    });
    await io.queuePublish('login_attempt', {
      userId: user.id, sessionId: '', email, ip, outcome: 'failed', at: now,
    });
    return { error: 'Unauthorized' };
  }

  // The signing service owns the HMAC; the Api stores only the session row.
  let issued;
  try {
    issued = await io.remote('Issuer', 'issue', { userId: user.id, ttlSeconds: 3600 });
  } catch (error) {
    return { error: 'Unavailable' };
  }
  const body = issued && issued.body ? issued.body : null;
  if (!issued || Number(issued.status) !== 200 || !body || !body.token) return { error: 'Unavailable' };

  const risk = Number(user.riskScore || 0);
  const session = {
    id: await io.new(),
    userId: user.id,
    tokenId: String(body.token).slice(-12),
    expiresAt: Number(body.expiresAt),
    ip,
    userAgent,
    risk,
    createdAt: now,
  };
  await io.insert('Session', session);
  await io.insert('LoginEvent', {
    id: await io.new(),
    userId: user.id,
    outcome: 'ok',
    ip,
    risk,
    at: now,
  });
  // A high-risk account is flagged, not locked: the caller gets a short status
  // it can turn into a step-up challenge.
  const status = risk >= 70 ? 'review' : 'active';
  await io.update('User', user.id, { lastLoginAt: now, status, riskScore: risk });
  await io.queuePublish('login_attempt', {
    userId: user.id, sessionId: session.id, email, ip, outcome: 'ok', at: now,
  });

  return {
    result: {
      user: loginView({ ...user, lastLoginAt: now, status, riskScore: risk }),
      token: String(body.token),
      expiresAt: Number(body.expiresAt),
      sessionId: session.id,
      risk,
      status,
    },
  };
}
