// The bytes go to S3 once. The queue message carries only keys and a digest,
// so a large backup never rides through Redis.
export async function createSnapshot(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const sourceId = String(input.sourceId || '');
  const content = String(input.content || '');
  if (!sourceId || !content) return { error: 'Invalid' };

  const source = await io.fetch('Source', sourceId);
  if (!source) return { error: 'NotFound' };
  if (source.ownerId !== actor.id) return { error: 'Forbidden' };

  const now = new Date().toISOString();
  const snapshotId = await io.new();
  const sourceKey = 'sources/' + sourceId + '/' + snapshotId + '.txt';
  const sizeBytes = Buffer.byteLength(content, 'utf8');
  const wholeDigest = await io.digest('sha256', content);

  await io.blobPut(sourceKey, content, 'text/plain; charset=utf-8');
  await io.insert('Snapshot', {
    id: snapshotId,
    sourceId,
    ownerId: actor.id,
    ownerEmail: String(source.ownerEmail || actor.email || ''),
    phase: 'queued',
    sourceKey,
    manifestKey: '',
    reportKey: '',
    sizeBytes,
    chunkCount: 0,
    storedBytes: 0,
    savedBytes: 0,
    wholeDigest,
    verified: false,
    createdAt: now,
    updatedAt: now,
  });
  await io.queuePublish('snapshot_requested', {
    snapshotId,
    sourceId,
    sourceKey,
    sizeBytes,
    wholeDigest,
    at: now,
  });
  return { result: { id: snapshotId, phase: 'queued', sizeBytes, wholeDigest } };
}
