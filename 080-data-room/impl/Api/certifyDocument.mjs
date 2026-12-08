export async function certifyDocument(input, io) {
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  const now = new Date().toISOString();
  const certId = 'cert-' + doc.id;
  const existing = await io.fetch('Certificate', certId);
  if (!existing) {
    await io.insert('Certificate', {
      id: certId,
      documentId: doc.id,
      roomId: doc.roomId,
      digest: doc.sha256,
      issuedAt: now,
    });
  }
  await io.update('Document', doc.id, { phase: 'certified', updatedAt: now });
  return { result: { id: doc.id, roomId: doc.roomId, phase: 'certified', sha256: doc.sha256 } };
}
