export async function getSnapshot(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const snapshot = await io.fetch('Snapshot', String(input.snapshotId || ''));
  if (!snapshot) return { error: 'NotFound' };
  if (snapshot.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: snapshot };
}
