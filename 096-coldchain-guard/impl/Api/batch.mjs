export async function batch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('logistics') && !roles.includes('quality') && !roles.includes('admin')) {
    return { error: 'Forbidden' };
  }
  const batchId = String(input.batchId || '').trim();
  if (!batchId) return { error: 'Invalid' };
  const row = await io.fetch('Batch', batchId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('quality') && !roles.includes('admin')) {
    const shipment = await io.fetch('Shipment', String(row.shipmentId || ''));
    if (!shipment || String(shipment.siteId) !== String(actor.id || '')) return { error: 'Forbidden' };
  }
  return { result: row };
}
