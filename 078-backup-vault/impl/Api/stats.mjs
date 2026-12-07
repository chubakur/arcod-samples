export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const sources = await io.count('Source', {});
  const snapshots = await io.count('Snapshot', {});
  const verified = await io.count('Snapshot', { where: { verified: true } });
  const storedBytes = await io.aggregate('Snapshot', { field: 'storedBytes', op: 'sum' });
  const savedBytes = await io.aggregate('Snapshot', { field: 'savedBytes', op: 'sum' });
  const total = storedBytes + savedBytes;
  const dedupPercent = total > 0 ? Math.round((savedBytes * 100) / total) : 0;
  return { result: { sources, snapshots, verified, storedBytes, savedBytes, dedupPercent } };
}
