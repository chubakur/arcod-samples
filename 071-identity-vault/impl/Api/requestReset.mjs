export async function requestReset(input, io) {
  const email = String(input.email || '').trim().toLowerCase();
  if (!email || email.indexOf('@') < 1) return { error: 'Invalid' };

  const found = await io.find('User', { where: { email }, limit: 1 });
  // No account enumeration: an unknown address answers the same shape.
  if (found.items.length === 0) return { result: { sent: true, expiresAt: 0 } };

  const user = found.items[0];
  const token = await io.new();
  const tokenHash = await io.digest('sha256', token);
  const expiresAt = Math.floor(Date.now() / 1000) + 900;
  await io.insert('Reset', {
    id: tokenHash,
    userId: user.id,
    tokenHash,
    expiresAt,
    usedAt: '',
  });
  await io.mailSend({
    from: 'no-reply@vault.local',
    to: email,
    subject: 'Reset your IdentityVault password',
    text: 'Open the reset form and paste this token:\n\n' + token + '\n\nIt expires in 15 minutes.',
  });
  return { result: { sent: true, expiresAt } };
}
