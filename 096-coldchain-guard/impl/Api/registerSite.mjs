// A site is keyed by the Keycloak subject; the email comes from the token.
export async function registerSite(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('logistics')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  const id = String(actor.id || '');
  if (!id) return { error: 'Invalid' };
  const existing = await io.fetch('Site', id);
  if (existing) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const row = {
    id,
    name,
    email: String(actor.email || '').toLowerCase(),
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Site', row);
  return { result: row };
}
