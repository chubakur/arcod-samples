export async function unsealDocument(input, io) {
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  const back = doc.digestMatch ? (doc.scanNote && doc.scanNote !== 'clean' ? 'flagged' : 'clean') : 'flagged';
  await io.update('Document', doc.id, { phase: back, updatedAt: new Date().toISOString() });
  return { result: { id: doc.id, roomId: doc.roomId, phase: 'sealed', sha256: doc.sha256 } };
}
