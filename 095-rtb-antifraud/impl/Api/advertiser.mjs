export async function advertiser(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('advertiser')) return { error: 'Forbidden' };
  const row = await io.fetch('Advertiser', String(actor.id || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
