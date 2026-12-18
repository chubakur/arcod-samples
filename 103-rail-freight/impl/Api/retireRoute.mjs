// Admin retires a route. Existing requests are unaffected; new requests for
// it answer 409 Conflict. The snapshot is refreshed so the Allocator sees
// active:false.
export async function retireRoute(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const routeId = String(input.routeId || '').trim();
  if (!routeId) return { error: 'Invalid' };
  const row = await io.fetch('Route', routeId);
  if (!row) return { error: 'NotFound' };
  if (row.active === false) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const updated = await io.updateWhere('Route', { id: routeId, active: true }, { active: false, updatedAt: now });
  if (!updated || Number(updated.updated) <= 0) return { error: 'Conflict' };
  const next = { ...row, active: false, updatedAt: now };
  await io.blobPut('routes/' + String(row.code || '') + '.json', JSON.stringify({
    code: row.code,
    originStation: row.originStation,
    destinationStation: row.destinationStation,
    distanceKm: row.distanceKm,
    allowedWagonType: row.allowedWagonType,
    maxWagons: row.maxWagons,
    maxTonsPerWagon: row.maxTonsPerWagon,
    active: false,
    updatedAt: now,
  }), 'application/json');
  return { result: next };
}
