export async function requestManifest(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  const page = await io.find('Document', { where: { roomId }, order: 'createdAt asc', limit: 500 });
  const rows = (page.items || []).map((doc) => ({
    id: doc.id,
    title: doc.title,
    filename: doc.filename,
    phase: doc.phase,
    sizeBytes: doc.sizeBytes,
    sha256: doc.sha256,
  }));
  const exportKey = 'rooms/' + roomId + '/export.json';
  await io.blobPut(exportKey, JSON.stringify({ roomId, name: room.name, docs: rows }), 'application/json');
  const now = new Date().toISOString();
  await io.update('Room', roomId, { exportKey, phase: 'exporting', updatedAt: now });
  await io.queuePublish('manifest_requested', { roomId, exportKey });
  return { result: { roomId, queued: true } };
}
