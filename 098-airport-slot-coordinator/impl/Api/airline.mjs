export async function airline(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('airline')) return { error: 'Forbidden' };
  const row = await io.fetch('Airline', String(actor.id || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
