export async function freightWaybillCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('shipper') && !roles.includes('admin')) return { error: 'Forbidden' };
  const requestId = String(input.requestId || '').trim();
  if (!requestId) return { error: 'Invalid' };
  const row = await io.fetch('FreightRequest', requestId);
  if (!row) return { error: 'NotFound' };
  const key = String(row.waybillCsvKey || '');
  if (String(row.state || '') !== 'invoiced' || !key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
