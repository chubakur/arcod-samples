// A heartbeat renews this user's presence for two minutes. The list of live
// users and the count go to the websocket topic, so the room sees who is here.
export async function heartbeat(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) {
    const member = await io.count('Member', { where: { roomId, userId: actor.id } });
    if (!member) return { error: 'Forbidden' };
  }

  const nowMs = Date.now();
  const now = new Date(nowMs).toISOString();
  const expiresAt = Math.floor(nowMs / 1000) + 120;
  const found = await io.find('Presence', { where: { roomId, userId: actor.id }, limit: 1 });
  const existing = (found.items || [])[0];
  if (existing) {
    await io.update('Presence', existing.id, {
      name: String(actor.name || actor.email || actor.id),
      lastSeenAt: Math.floor(nowMs / 1000),
      expiresAt,
    });
  } else {
    await io.insert('Presence', {
      id: await io.new(),
      roomId,
      userId: actor.id,
      name: String(actor.name || actor.email || actor.id),
      lastSeenAt: Math.floor(nowMs / 1000),
      expiresAt,
      createdAt: now,
    });
  }

  const page = await io.find('Presence', { where: { roomId }, limit: 500 });
  const epoch = Math.floor(nowMs / 1000);
  const users = [];
  for (const row of page.items || []) {
    if (Number(row.expiresAt) > epoch && users.indexOf(row.name) < 0) users.push(row.name);
  }
  await io.publish('room:' + roomId, { type: 'presence', online: users.length, users });
  return { result: { roomId, online: users.length, users, at: now } };
}
