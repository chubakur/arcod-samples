// The archive consumer writes the object key asynchronously. A short poll on
// this read op is how the smoke test observes that the Go consumer ran.
export async function fingerprint(input, io) {
  const actor = await io.actor();
  const batchId = String(input.batchId || '').trim();
  if (!batchId) return { error: 'NotFound' };
  const row = await io.fetch('Batch', batchId);
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  const key = await io.get('fingerprint:' + batchId);
  return { result: { key: key ? String(key) : null } };
}
