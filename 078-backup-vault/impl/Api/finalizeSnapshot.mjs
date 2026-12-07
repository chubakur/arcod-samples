export async function finalizeSnapshot(input, io) {
  const snapshotId = String(input.snapshotId || '');
  if (!snapshotId) return { result: { updated: false } };
  const snapshot = await io.fetch('Snapshot', snapshotId);
  if (!snapshot) return { result: { updated: false } };
  const ok = input.ok === true;
  const now = new Date().toISOString();
  const phase = ok ? 'verified' : 'failed';
  await io.update('Snapshot', snapshotId, {
    phase,
    verified: ok,
    chunkCount: Number(input.chunks || 0),
    storedBytes: Number(input.storedBytes || 0),
    savedBytes: Number(input.savedBytes || 0),
    manifestKey: String(input.manifestKey || snapshot.manifestKey || ''),
    reportKey: String(input.reportKey || ''),
    updatedAt: now,
  });
  if (snapshot.ownerEmail) {
    await io.mailSend({
      from: 'vault@backups.test',
      to: String(snapshot.ownerEmail),
      subject: ok ? 'Snapshot verified' : 'Snapshot verification failed',
      text: 'Snapshot ' + snapshotId + ' is ' + phase + '.' + String.fromCharCode(10)
        + 'Chunks: ' + String(input.chunks || 0) + String.fromCharCode(10)
        + 'Stored bytes: ' + String(input.storedBytes || 0) + String.fromCharCode(10)
        + 'Saved by dedup: ' + String(input.savedBytes || 0) + String.fromCharCode(10),
    });
  }
  return { result: { updated: true, phase } };
}
