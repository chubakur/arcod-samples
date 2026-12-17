export async function manifestCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('carrier') || roles.includes('regulator') || roles.includes('admin');
  if (!allowed) return { error: 'Forbidden' };
  const manifestId = String(input.manifestId || '').trim();
  if (!manifestId) return { error: 'Invalid' };
  const row = await io.fetch('Manifest', manifestId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('regulator') && !roles.includes('admin')) {
    if (String(row.carrierId || '') !== String(actor.id || '')) return { error: 'Forbidden' };
  }
  const key = String(row.csvKey || '');
  if (!key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
