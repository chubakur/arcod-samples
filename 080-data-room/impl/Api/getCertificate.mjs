export async function getCertificate(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const doc = await io.fetch('Document', String(input.documentId || ''));
  if (!doc) return { error: 'NotFound' };
  const room = await io.fetch('Room', doc.roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  const cert = await io.fetch('Certificate', 'cert-' + doc.id);
  if (!cert) return { error: 'NotFound' };
  return { result: cert };
}
