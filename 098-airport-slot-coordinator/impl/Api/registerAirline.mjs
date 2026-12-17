// An airline is keyed by the Keycloak subject; historySlots carries the
// grandfathering right used later by the allocator.
export async function registerAirline(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('airline')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  const code = String(input.code || '').trim().toUpperCase();
  const historySlots = Number(input.historySlots);
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!/^[A-Z0-9]{2,3}$/.test(code)) return { error: 'Invalid' };
  if (!Number.isInteger(historySlots) || historySlots < 0 || historySlots > 100) return { error: 'Invalid' };
  const id = String(actor.id || '');
  if (!id) return { error: 'Invalid' };
  const existing = await io.fetch('Airline', id);
  if (existing) return { error: 'Conflict' };
  const duplicate = await io.find('Airline', { where: { code }, limit: 1 });
  const rows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const row = {
    id,
    code,
    name,
    email: String(actor.email || '').toLowerCase(),
    historySlots,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Airline', row);
  return { result: row };
}
