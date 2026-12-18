export async function orderInvoiceCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('dispatcher') && !roles.includes('admin')) return { error: 'Forbidden' };
  const orderId = String(input.orderId || '').trim();
  if (!orderId) return { error: 'Invalid' };
  const row = await io.fetch('Order', orderId);
  if (!row) return { error: 'NotFound' };
  const key = String(row.invoiceCsvKey || '');
  if (String(row.state || '') !== 'priced' || !key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}