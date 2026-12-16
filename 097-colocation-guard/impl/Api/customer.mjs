export async function customer(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('customer')) return { error: 'Forbidden' };
  const row = await io.fetch('Customer', String(actor.id || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
