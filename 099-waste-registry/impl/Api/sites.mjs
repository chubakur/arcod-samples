export async function sites(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('carrier') || roles.includes('regulator') || roles.includes('admin');
  if (!allowed) return { error: 'Forbidden' };
  const rows = await io.find('Site', { where: {}, limit: 100 });
  return { result: Array.isArray(rows) ? rows : ((rows && rows.items) || []) };
}
