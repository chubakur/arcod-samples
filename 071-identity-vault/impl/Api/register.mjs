// A registration writes the account and asks the queue for the welcome letter:
// the request does not wait for the relay.
function userView(user) {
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

export async function register(input, io) {
  const email = String(input.email || '').trim().toLowerCase();
  const password = String(input.password || '');
  const name = String(input.name || '').trim();
  if (!email || email.indexOf('@') < 1 || password.length < 8 || !name) return { error: 'Invalid' };

  const existing = await io.find('User', { where: { email }, limit: 1 });
  if (existing.items.length > 0) return { error: 'Conflict' };

  const now = new Date().toISOString();
  const user = {
    id: await io.new(),
    email,
    name,
    passwordHash: await io.hash(password),
    riskScore: 0,
    status: 'active',
    createdAt: now,
    lastLoginAt: '',
  };
  await io.insert('User', user);
  await io.queuePublish('welcome', { email, name });
  return { result: userView(user) };
}
