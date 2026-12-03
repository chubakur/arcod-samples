export async function confirmReset(input, io) {
  const token = String(input.token || '');
  const newPassword = String(input.newPassword || '');
  if (!token || newPassword.length < 8) return { error: 'Invalid' };

  const tokenHash = await io.digest('sha256', token);
  const reset = await io.fetch('Reset', tokenHash);
  if (!reset) return { error: 'NotFound' };
  if (String(reset.usedAt || '')) return { error: 'Conflict' };
  if (Number(reset.expiresAt || 0) < Math.floor(Date.now() / 1000)) return { error: 'Conflict' };

  const now = new Date().toISOString();
  const user = await io.fetch('User', reset.userId);
  if (!user) return { error: 'NotFound' };
  await io.update('User', user.id, { passwordHash: await io.hash(newPassword), status: 'active' });
  await io.update('Reset', reset.id, { usedAt: now });

  // Every existing session dies with the password: a reset is also a logout.
  const page = await io.find('Session', { where: { userId: user.id }, limit: 200 });
  for (const row of page.items) await io.remove('Session', row.id);

  await io.mailSend({
    from: 'no-reply@vault.local',
    to: user.email,
    subject: 'Your IdentityVault password changed',
    text: 'The password of ' + user.email + ' was changed at ' + now + '. All sessions were signed out.',
  });
  return { result: { ok: true, sessionsRevoked: page.items.length } };
}
