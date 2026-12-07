export async function requestRestore(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const snapshot = await io.fetch('Snapshot', String(input.snapshotId || ''));
  if (!snapshot) return { error: 'NotFound' };
  if (snapshot.ownerId !== actor.id) return { error: 'Forbidden' };
  if (snapshot.phase !== 'verified') return { error: 'Conflict' };

  const now = new Date().toISOString();
  const restoreId = await io.new();
  await io.insert('Restore', {
    id: restoreId,
    snapshotId: snapshot.id,
    ownerId: actor.id,
    ownerEmail: String(snapshot.ownerEmail || actor.email || ''),
    phase: 'queued',
    targetKey: 'restores/' + restoreId + '.bin',
    sizeBytes: 0,
    digest: '',
    createdAt: now,
    updatedAt: now,
  });
  await io.queuePublish('restore_requested', {
    restoreId,
    snapshotId: snapshot.id,
    manifestKey: snapshot.manifestKey,
    at: now,
  });
  return { result: { id: restoreId, snapshotId: snapshot.id, phase: 'queued' } };
}
