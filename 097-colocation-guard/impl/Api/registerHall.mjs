// Operations registers a colocation hall with its region and power capacity.
export async function registerHall(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('ops') && !roles.includes('admin')) return { error: 'Forbidden' };
  const name = String(input.name || '').trim();
  const region = String(input.region || '').trim().toLowerCase();
  const capacityKw = Number(input.capacityKw);
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!/^[a-z0-9-]{2,20}$/.test(region)) return { error: 'Invalid' };
  if (!Number.isInteger(capacityKw) || capacityKw < 10 || capacityKw > 100000) return { error: 'Invalid' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = { id, name, region, capacityKw, createdAt: now };
  await io.insert('Hall', row);
  return { result: row };
}
