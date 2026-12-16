export async function batchCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('customer') || roles.includes('ops') || roles.includes('admin');
  if (!allowed) return { error: 'Forbidden' };
  const batchId = String(input.batchId || '').trim();
  if (!batchId) return { error: 'Invalid' };
  const row = await io.fetch('Batch', batchId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('ops') && !roles.includes('admin')) {
    const contract = await io.fetch('Contract', String(row.contractId || ''));
    if (!contract || String(contract.customerId) !== String(actor.id || '')) return { error: 'Forbidden' };
  }
  const key = String(row.csvKey || '');
  if (!key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
