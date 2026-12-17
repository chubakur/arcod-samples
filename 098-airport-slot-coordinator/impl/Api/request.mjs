export async function request(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const allowed = roles.includes('airline') || roles.includes('coordinator') || roles.includes('admin');
  if (!allowed) return { error: 'Forbidden' };
  const requestId = String(input.requestId || '').trim();
  if (!requestId) return { error: 'Invalid' };
  const row = await io.fetch('SlotRequest', requestId);
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('coordinator') && !roles.includes('admin')) {
    if (String(row.airlineId || '') !== String(actor.id || '')) return { error: 'Forbidden' };
  }
  return { result: row };
}
