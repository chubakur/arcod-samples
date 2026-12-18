export async function artifact(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('registrar') && !roles.includes('admin')) return { error: 'Forbidden' };
  const code = String(input.code || '').trim().toUpperCase();
  if (!code) return { error: 'Invalid' };
  const found = await io.find('Artifact', { where: { code }, limit: 1 });
  const rows = Array.isArray(found) ? found : ((found && found.items) || []);
  if (rows.length === 0) return { error: 'NotFound' };
  return { result: rows[0] };
}
