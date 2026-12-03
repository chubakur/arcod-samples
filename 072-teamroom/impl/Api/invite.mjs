// Only the owner invites. The code is mailed; it is never returned in the
// response body, so the address owner is the only reader.
export async function invite(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const email = String(input.email || '').trim().toLowerCase();
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  if (room.phase === 'archived') return { error: 'Conflict' };

  const code = String(await io.new()).replace(/-/g, '').slice(0, 10);
  await io.insert('Invite', {
    id: await io.new(),
    roomId,
    email,
    code,
    invitedBy: actor.id,
    createdAt: new Date().toISOString(),
    usedAt: null,
  });

  await io.mailSend({
    from: 'rooms@teamroom.test',
    to: email,
    subject: 'Join ' + room.title + ' on TeamRoom',
    text: 'You are invited to the room "' + room.title + '" (/' + room.slug + ').' + String.fromCharCode(10)
      + 'Your one-time code: ' + code + String.fromCharCode(10)
      + 'Open TeamRoom and join with this code. It is single use.',
  });
  return { result: { sent: true, expiresAt: 0 } };
}
