export async function contract(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('customer') || roles.includes('ops') || roles.includes('admin');
  if (!allowed) return { error: 'Forbidden' };
  const contractId = String(input.contractId || '').trim();
  if (!contractId) return { error: 'Invalid' };
  const row = await io.fetch('Contract', contractId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('ops') && !roles.includes('admin') && String(row.customerId) !== String(actor.id || '')) {
    return { error: 'Forbidden' };
  }
  return { result: row };
}
