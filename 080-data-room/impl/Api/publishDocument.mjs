export async function publishDocument(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  const room = await io.fetch('Room', doc.roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  if (doc.phase === 'uploaded') return { error: 'Conflict' };
  await io.queuePublish('publish_requested', { documentId: doc.id });
  return { result: { id: doc.id, roomId: doc.roomId, phase: doc.phase, sha256: doc.sha256 } };
}
