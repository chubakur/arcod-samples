// The same read without the write: who is still inside the two-minute window.
export async function presence(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) {
    const member = await io.count('Member', { where: { roomId, userId: actor.id } });
    if (!member) return { error: 'Forbidden' };
  }
  const page = await io.find('Presence', { where: { roomId }, limit: 500 });
  const epoch = Math.floor(Date.now() / 1000);
  const users = [];
  for (const row of page.items || []) {
    if (Number(row.expiresAt) > epoch && users.indexOf(row.name) < 0) users.push(row.name);
  }
  return { result: { roomId, online: users.length, users, at: new Date().toISOString() } };
}
