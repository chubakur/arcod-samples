export async function artifacts(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('registrar') && !roles.includes('admin')) return { error: 'Forbidden' };
  const found = await io.find('Artifact', { where: {}, limit: 200 });
  const rows = (Array.isArray(found) ? found : ((found && found.items) || []))
    .sort((a, b) => String(a.code || '').localeCompare(String(b.code || '')));
  return { result: rows };
}
