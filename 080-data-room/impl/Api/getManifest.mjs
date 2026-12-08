export async function getManifest(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  const manifest = await io.fetch('Manifest', roomId);
  if (!manifest || !manifest.reportKey) return { error: 'Conflict' };
  const bytes = await io.blobGetBytes(manifest.reportKey);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}
