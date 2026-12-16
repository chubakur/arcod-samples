// A customer is keyed by the Keycloak subject; the email comes from the token.
export async function registerCustomer(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('customer')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  const id = String(actor.id || '');
  if (!id) return { error: 'Invalid' };
  const existing = await io.fetch('Customer', id);
  if (existing) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const row = {
    id,
    name,
    email: String(actor.email || '').toLowerCase(),
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Customer', row);
  return { result: row };
}
