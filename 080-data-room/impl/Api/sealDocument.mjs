export async function sealDocument(input, io) {
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  await io.update('Document', doc.id, { phase: 'sealed', updatedAt: new Date().toISOString() });
  return { result: { id: doc.id, roomId: doc.roomId, phase: 'sealed', sha256: doc.sha256 } };
}
