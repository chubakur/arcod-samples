export async function returnAct(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist') && !roles.includes('admin')) return { error: 'Forbidden' };
  const returnId = String(input.returnId || '').trim();
  if (!returnId) return { error: 'Invalid' };
  const row = await io.fetch('ReturnRequest', returnId);
  if (!row) return { error: 'NotFound' };
  const key = String(row.actKey || '');
  if (!key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
