// A member writes a comment. The mention count is the number of @tokens in the
// text; the room update and the activity event are the observable effects.
export async function comment(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const text = String(input.text || '').trim();
  if (!text || text.length > 4000) return { error: 'Invalid' };

  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.phase !== 'open') return { error: 'Forbidden' };
  if (room.ownerId !== actor.id) {
    const member = await io.count('Member', { where: { roomId, userId: actor.id } });
    if (!member) return { error: 'Forbidden' };
  }

  const now = new Date().toISOString();
  const mentions = (text.match(/@[A-Za-z0-9_.-]+/g) || []).length;
  const row = {
    id: await io.new(),
    roomId,
    authorId: actor.id,
    authorName: String(actor.name || actor.email || actor.id),
    text,
    mentions,
    createdAt: now,
  };
  await io.insert('Comment', row);
  await io.update('Room', roomId, {
    commentCount: Number(room.commentCount || 0) + 1,
    updatedAt: now,
  });
  await io.queuePublish('activity_recorded', {
    roomId,
    kind: 'comment',
    mentions,
    at: now,
  });
  await io.publish('room:' + roomId, {
    type: 'comment',
    id: row.id,
    author: row.authorName,
    mentions,
    text: text.slice(0, 120),
  });
  return { result: row };
}
