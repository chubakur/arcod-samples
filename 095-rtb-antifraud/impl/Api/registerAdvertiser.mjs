// The advertiser account is keyed by the Keycloak subject. The email comes
// from the token, never from the body; a second registration is a conflict.
export async function registerAdvertiser(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('advertiser')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  const id = String(actor.id || '');
  if (!id) return { error: 'Invalid' };
  const existing = await io.fetch('Advertiser', id);
  if (existing) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const row = {
    id,
    name,
    email: String(actor.email || '').toLowerCase(),
    balanceCents: 0,
    reservedCents: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Advertiser', row);
  return { result: row };
}
