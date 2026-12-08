// The body is base64 because a bytes parameter is a JSON string. Decoding it
// restores the exact bytes: the digest is taken from the Buffer (#116), and the
// multipart upload gets 256 KiB slices so an object over 8 MiB never sits in
// one S3 part. The declared bytes(max: 16mb) is this route's body ceiling.
export async function uploadDocument(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  const title = String(input.title || '').trim();
  const filename = String(input.filename || '').trim();
  if (!title || !filename) return { error: 'Invalid' };

  const content = Buffer.from(String(input.content || ''), 'base64');
  if (content.length === 0) return { error: 'Invalid' };

  const documentId = await io.new();
  const objectKey = 'rooms/' + roomId + '/' + documentId + '/' + filename;
  const contentType = String(input.contentType || 'application/octet-stream');
  const sha256 = await io.digest('sha256', content);

  async function* slices(buf) {
    const step = 262144;
    for (let offset = 0; offset < buf.length; offset += step) {
      yield buf.subarray(offset, Math.min(offset + step, buf.length));
    }
  }

  await io.blobPutStream(objectKey, slices(content), contentType);
  const now = new Date().toISOString();
  await io.insert('Document', {
    id: documentId,
    roomId,
    title,
    filename,
    contentType,
    objectKey,
    sizeBytes: content.length,
    sha256,
    inspectorSha256: '',
    digestMatch: false,
    version: 1,
    phase: 'uploaded',
    scanNote: '',
    createdAt: now,
    updatedAt: now,
  });
  await io.updateWhere('Room', { id: roomId }, {
    docs: { inc: 1 },
    bytes: { inc: content.length },
    updatedAt: now,
  });

  // The audit row names its batch: a retried upload lands once.
  await io.olapAppend('AuditEvent', {
    id: 'upload-' + documentId,
    roomId,
    documentId,
    kind: 'uploaded',
    actor: String(actor.email || actor.id || ''),
    at: now,
  }, { idempotencyKey: 'upload:' + documentId });

  await io.queuePublish('doc_requested', {
    documentId,
    roomId,
    objectKey,
    declaredBytes: content.length,
    occurredAt: now,
  });
  return { result: { id: documentId, roomId, phase: 'uploaded', sha256 } };
}
