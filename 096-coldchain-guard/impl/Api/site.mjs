export async function site(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('logistics')) return { error: 'Forbidden' };
  const row = await io.fetch('Site', String(actor.id || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
