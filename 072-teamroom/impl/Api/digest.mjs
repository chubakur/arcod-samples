// The owner asks for a digest. The counters live in the Python consumer, so the
// API only queues the request and answers 202.
export async function digest(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  await io.queuePublish('digest_requested', {
    roomId,
    ownerEmail: String(room.ownerEmail || ''),
  });
  return { result: { roomId, queued: true } };
}
