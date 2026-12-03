// Attachments are text in this example: the body carries the content itself and
// the object store keeps it. The row points at the key; the count moves on the
// room and an activity event tells the tally consumer.
export async function upload(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const name = String(input.name || '').trim();
  const content = String(input.content !== undefined ? input.content : '');
  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!/^[A-Za-z0-9._ -]+$/.test(name) || name.indexOf('..') >= 0) return { error: 'Invalid' };
  if (!content || content.length > 20000) return { error: 'Invalid' };

  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.phase !== 'open') return { error: 'Forbidden' };
  if (room.ownerId !== actor.id) {
    const member = await io.count('Member', { where: { roomId, userId: actor.id } });
    if (!member) return { error: 'Forbidden' };
  }

  const now = new Date().toISOString();
  const id = await io.new();
  const key = 'attachments/' + roomId + '/' + id;
  const size = new TextEncoder().encode(content).length;
  const contentType = 'text/plain; charset=utf-8';
  await io.blobPut(key, content, contentType);

  const row = {
    id,
    roomId,
    name,
    contentType,
    size,
    blobKey: key,
    uploadedBy: actor.id,
    createdAt: now,
  };
  await io.insert('Attachment', row);
  await io.update('Room', roomId, {
    attachmentCount: Number(room.attachmentCount || 0) + 1,
    updatedAt: now,
  });
  await io.queuePublish('activity_recorded', {
    roomId,
    kind: 'attachment',
    mentions: 0,
    at: now,
  });
  await io.publish('room:' + roomId, {
    type: 'attachment',
    id,
    name,
    size,
  });
  return { result: row };
}
