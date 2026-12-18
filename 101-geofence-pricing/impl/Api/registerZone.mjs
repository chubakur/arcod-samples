// Admin registers a service zone. Boundary is WKT POLYGON; an existing zone
// that intersects it (shared edge included) is refused, as is a duplicate code.
// The snapshot in zones/<code>.json is what Go Planner and Python Pricer read.
function zvRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function registerZone(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const code = String(input.code || '').trim().toUpperCase();
  const name = String(input.name || '').trim();
  const boundary = String(input.boundary || '').trim();
  const baseCents = Number(input.baseCents);
  const perKmCents = Number(input.perKmCents);
  const surgePermille = Number(input.surgePermille);
  const taxPermille = Number(input.taxPermille);
  const maxKm = Number(input.maxKm);
  if (!/^[A-Z]{3}$/.test(code)) return { error: 'Invalid' };
  if (name.length < 2 || name.length > 100) return { error: 'Invalid' };
  if (!/^POLYGON\s*\(\(/i.test(boundary)) return { error: 'Invalid' };
  if (!Number.isInteger(baseCents) || baseCents < 0 || baseCents > 1000000) return { error: 'Invalid' };
  if (!Number.isInteger(perKmCents) || perKmCents < 0 || perKmCents > 100000) return { error: 'Invalid' };
  if (!Number.isInteger(surgePermille) || surgePermille < 0 || surgePermille > 1000) return { error: 'Invalid' };
  if (!Number.isInteger(taxPermille) || taxPermille < 0 || taxPermille > 500) return { error: 'Invalid' };
  if (!Number.isInteger(maxKm) || maxKm < 1 || maxKm > 2000) return { error: 'Invalid' };
  const duplicate = zvRows(await io.find('Zone', { where: { code }, limit: 1 }));
  if (duplicate.length > 0) return { error: 'Conflict' };
  const overlap = zvRows(await io.find('Zone', {
    where: { boundary: { intersects: boundary } },
    limit: 1,
  }));
  if (overlap.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    code,
    name,
    boundary,
    baseCents,
    perKmCents,
    surgePermille,
    taxPermille,
    maxKm,
    active: true,
    orders: 0,
    revenueCents: 0,
    taxCents: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Zone', row);
  await io.blobPut('zones/' + code + '.json', JSON.stringify({
    code,
    name,
    boundary,
    baseCents,
    perKmCents,
    surgePermille,
    taxPermille,
    maxKm,
    active: true,
    updatedAt: now,
  }), 'application/json');
  return { result: row };
}