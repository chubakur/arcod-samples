export async function getRestore(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const restore = await io.fetch('Restore', String(input.restoreId || ''));
  if (!restore) return { error: 'NotFound' };
  if (restore.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: restore };
}
