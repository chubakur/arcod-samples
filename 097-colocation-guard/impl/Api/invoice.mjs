export async function invoice(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('customer') || roles.includes('ops') || roles.includes('admin');
  if (!allowed) return { error: 'Forbidden' };
  const invoiceId = String(input.invoiceId || '').trim();
  if (!invoiceId) return { error: 'Invalid' };
  const row = await io.fetch('Invoice', invoiceId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('ops') && !roles.includes('admin') && String(row.customerId) !== String(actor.id || '')) {
    return { error: 'Forbidden' };
  }
  return { result: row };
}
