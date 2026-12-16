export async function shipment(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('quality') || roles.includes('admin') || roles.includes('logistics');
  if (!allowed) return { error: 'Forbidden' };
  const shipmentId = String(input.shipmentId || '').trim();
  if (!shipmentId) return { error: 'Invalid' };
  const row = await io.fetch('Shipment', shipmentId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('quality') && !roles.includes('admin') && String(row.siteId) !== String(actor.id || '')) {
    return { error: 'Forbidden' };
  }
  return { result: row };
}
