export async function carrier(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('carrier')) return { error: 'Forbidden' };
  const row = await io.fetch('Carrier', String(actor.id || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
