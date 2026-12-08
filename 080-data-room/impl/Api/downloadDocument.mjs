// The object comes back as a stream and is collected into the response: the
// download path never calls blobGetBytes.
export async function downloadDocument(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  const room = await io.fetch('Room', doc.roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  const stream = await io.blobReadStream(doc.objectKey);
  if (!stream) return { error: 'NotFound' };
  const chunks = [];
  for await (const chunk of stream) chunks.push(Buffer.from(chunk));
  return { result: Buffer.concat(chunks) };
}
