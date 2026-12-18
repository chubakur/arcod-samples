export async function wagons(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('shipper') && !roles.includes('admin')) return { error: 'Forbidden' };
  const found = await io.find('Wagon', { where: {}, limit: 500 });
  const rows = (Array.isArray(found) ? found : ((found && found.items) || []))
    .sort((a, b) => String(a.wagonNo || '').localeCompare(String(b.wagonNo || '')));
  return { result: rows };
}
