export async function rescanDocument(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  const room = await io.fetch('Room', doc.roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  if (doc.phase === 'published' || doc.phase === 'certified') return { error: 'Conflict' };
  // The same occurredAt: a second inspection must produce the identical
  // ClickHouse row, which is what the idempotency key dedupes.
  await io.queuePublish('doc_requested', {
    documentId: doc.id,
    roomId: doc.roomId,
    objectKey: doc.objectKey,
    declaredBytes: doc.sizeBytes,
    occurredAt: doc.createdAt,
  });
  return { result: { id: doc.id, roomId: doc.roomId, phase: doc.phase, sha256: doc.sha256 } };
}
