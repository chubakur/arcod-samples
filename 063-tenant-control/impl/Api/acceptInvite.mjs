// The token is the only credential a new member needs beyond the login: it
// names the workspace, so an invitation cannot be replayed into another one.
export async function acceptInvite(input, io) {
  const actor = await io.actor();
  const token = String(input.token || '');
  const rows = await io.find('Invite', { where: { token }, limit: 1 });
  if (rows.items.length === 0) return { error: 'NotFound' };
  const invite = rows.items[0];
  if (invite.phase !== 'pending') return { error: 'Conflict' };
  if (new Date(invite.expiresAt).getTime() < Date.now()) {
    await io.update('Invite', invite.id, { phase: 'expired' });
    return { error: 'Conflict' };
  }

  const member = {
    id: await io.new(),
    tenantId: invite.tenantId,
    userId: actor.id,
    email: invite.email,
    role: invite.role,
    status: 'active',
    joinedAt: new Date().toISOString(),
  };
  await io.insert('Member', member);
  await io.update('Invite', invite.id, { phase: 'accepted' });
  await io.queuePublish('audit', { tenantId: invite.tenantId, action: 'member.accepted' });
  return { result: member };
}
