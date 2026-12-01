// Seats are bounded by a count, not by a cached number: members plus pending
// invitations must stay under the tenant's limit before a letter goes out.
const ROLE = new Set(['admin', 'member', 'viewer']);

export async function invite(input, io) {
  const actor = await io.actor();
  const tenantId = String(input.tenantId || '');
  const email = String(input.email || '').trim().toLowerCase();
  const role = String(input.role || 'member').trim().toLowerCase();

  if (!email || !email.includes('@') || email.length > 160) return { error: 'Invalid' };
  if (!ROLE.has(role)) return { error: 'Invalid' };

  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant) return { error: 'NotFound' };
  if (tenant.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const members = await io.count('Member', { where: { tenantId } });
  const pending = await io.count('Invite', { where: { tenantId, phase: 'pending' } });
  if (members + pending >= tenant.seatLimit) return { error: 'Conflict' };

  const invite = {
    id: await io.new(),
    tenantId,
    email,
    role,
    token: await io.new(),
    phase: 'pending',
    expiresAt: new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString(),
    createdAt: new Date().toISOString(),
  };
  await io.insert('Invite', invite);
  await io.mailSend({
    from: 'control@tenants.test',
    to: email,
    subject: 'You are invited to ' + tenant.name,
    text: 'Join ' + tenant.name + ' as ' + role + '.\n'
      + 'token: ' + invite.token + '\n'
      + 'expires: ' + invite.expiresAt + '\n',
  });
  await io.queuePublish('audit', { tenantId, action: 'member.invited' });
  return { result: invite };
}
