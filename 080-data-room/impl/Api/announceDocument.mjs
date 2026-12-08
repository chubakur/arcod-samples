export async function announceDocument(input, io) {
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  const now = new Date().toISOString();
  await io.update('Document', doc.id, { phase: 'published', updatedAt: now });
  await io.publish('room:' + doc.roomId, {
    type: 'document_published',
    documentId: doc.id,
    title: doc.title,
    sha256: doc.sha256,
    at: now,
  });
  const room = await io.fetch('Room', doc.roomId);
  if (room && room.ownerEmail) {
    await io.mailSend({
      from: 'vault@data-room.test',
      to: String(room.ownerEmail),
      subject: 'Data room: ' + doc.title + ' is published',
      text: 'Digest: ' + doc.sha256 + String.fromCharCode(10) + 'Room: ' + room.name + String.fromCharCode(10),
    });
  }
  return { result: { id: doc.id, roomId: doc.roomId, phase: 'published', sha256: doc.sha256 } };
}
