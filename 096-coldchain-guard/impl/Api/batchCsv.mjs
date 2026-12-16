export async function batchCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('quality') && !roles.includes('admin')) return { error: 'Forbidden' };
  const batchId = String(input.batchId || '').trim();
  if (!batchId) return { error: 'Invalid' };
  const row = await io.fetch('Batch', batchId);
  if (!row) return { error: 'NotFound' };
  const key = String(row.csvKey || '');
  if (!key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
