export async function downloadRestore(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const restore = await io.fetch('Restore', String(input.restoreId || ''));
  if (!restore) return { error: 'NotFound' };
  if (restore.ownerId !== actor.id) return { error: 'Forbidden' };
  if (restore.phase !== 'ready') return { error: 'Conflict' };
  const bytes = await io.blobGetBytes(restore.targetKey);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}
