// The invited address is the identity: the caller must present the code that
// was mailed to that address. A second join returns the same member row.
export async function join(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const code = String(input.code || '').trim();
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.phase === 'archived') return { error: 'Conflict' };

  const already = await io.find('Member', { where: { roomId, userId: actor.id }, limit: 1 });
  if ((already.items || []).length) return { result: already.items[0] };

  const invites = await io.find('Invite', { where: { roomId, email: actor.email }, order: 'createdAt desc', limit: 10 });
  const match = (invites.items || []).find((row) => row.code === code && !row.usedAt);
  if (!match) return { error: 'Forbidden' };

  const member = {
    id: await io.new(),
    roomId,
    userId: actor.id,
    email: actor.email,
    name: String(actor.name || actor.email),
    role: 'member',
    joinedAt: new Date().toISOString(),
  };
  await io.insert('Member', member);
  await io.update('Invite', match.id, { usedAt: member.joinedAt });
  return { result: member };
}
