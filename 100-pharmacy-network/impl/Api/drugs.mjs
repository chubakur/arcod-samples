export async function drugs(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist') && !roles.includes('admin')) return { error: 'Forbidden' };
  const found = await io.find('Drug', { where: {}, limit: 200 });
  const rows = (Array.isArray(found) ? found : ((found && found.items) || []))
    .sort((a, b) => String(a.sku || '').localeCompare(String(b.sku || '')));
  return { result: rows };
}
