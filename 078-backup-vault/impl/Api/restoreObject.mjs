// Rebuild the object in manifest order, then check the digest the API recorded
// before chunking. A missing or corrupt chunk fails the restore instead of
// publishing a short file.
export async function restoreObject(input, io) {
  const restoreId = String(input.restoreId || '');
  const snapshotId = String(input.snapshotId || '');
  if (!restoreId || !snapshotId) return { result: { ok: false } };
  const restore = await io.fetch('Restore', restoreId);
  const snapshot = await io.fetch('Snapshot', snapshotId);
  if (!restore || !snapshot) return { result: { ok: false } };

  const now = new Date().toISOString();
  let manifest;
  try {
    const text = await io.blobGet(String(input.manifestKey || snapshot.manifestKey || ''));
    manifest = JSON.parse(String(text || '{}'));
  } catch (err) {
    await io.update('Restore', restoreId, { phase: 'failed', updatedAt: now });
    return { result: { ok: false, reason: 'manifest' } };
  }

  const parts = [];
  for (const chunk of (manifest.chunks || [])) {
    const bytes = await io.blobGetBytes(String(chunk.key || ''));
    if (!bytes) {
      await io.update('Restore', restoreId, { phase: 'failed', updatedAt: now });
      return { result: { ok: false, reason: 'missing_chunk' } };
    }
    parts.push(bytes);
  }
  const restored = Buffer.concat(parts);
  const digest = await io.digest('sha256', restored.toString('utf8'));
  const expected = String(snapshot.wholeDigest || '');
  if (digest !== expected) {
    await io.update('Restore', restoreId, { phase: 'failed', updatedAt: now });
    return { result: { ok: false, reason: 'digest' } };
  }

  await io.blobPutBytes(restore.targetKey, restored, 'application/octet-stream');
  await io.update('Restore', restoreId, {
    phase: 'ready',
    sizeBytes: restored.length,
    digest,
    updatedAt: now,
  });
  if (restore.ownerEmail) {
    await io.mailSend({
      from: 'vault@backups.test',
      to: String(restore.ownerEmail),
      subject: 'Restore is ready',
      text: 'Restore ' + restoreId + ' of snapshot ' + snapshotId + ' is ready.' + String.fromCharCode(10)
        + 'Bytes: ' + restored.length + String.fromCharCode(10),
    });
  }
  return { result: { ok: true, bytes: restored.length, digest } };
}
