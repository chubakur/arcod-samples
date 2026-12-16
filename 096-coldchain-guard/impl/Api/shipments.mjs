export async function shipments(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('quality') && !roles.includes('admin')) return { error: 'Forbidden' };
  const rows = await io.find('Shipment', { where: {}, limit: 200 });
  return { result: Array.isArray(rows) ? rows : ((rows && rows.items) || []) };
}
