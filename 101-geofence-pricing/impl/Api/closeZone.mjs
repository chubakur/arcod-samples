// Admin closes a zone. Existing orders are unaffected; new orders with a
// pickup or dropoff in it answer 409 Conflict. The snapshot is refreshed so
// consumers see active:false.
export async function closeZone(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const zoneId = String(input.zoneId || '').trim();
  if (!zoneId) return { error: 'Invalid' };
  const row = await io.fetch('Zone', zoneId);
  if (!row) return { error: 'NotFound' };
  if (row.active === false) return { error: 'Conflict' };
  const now = new Date().toISOString();
  const updated = await io.updateWhere('Zone', { id: zoneId, active: true }, { active: false, updatedAt: now });
  if (!updated || Number(updated.updated) <= 0) return { error: 'Conflict' };
  const next = { ...row, active: false, updatedAt: now };
  await io.blobPut('zones/' + String(row.code || '') + '.json', JSON.stringify({
    code: row.code,
    name: row.name,
    boundary: row.boundary,
    baseCents: row.baseCents,
    perKmCents: row.perKmCents,
    surgePermille: row.surgePermille,
    taxPermille: row.taxPermille,
    maxKm: row.maxKm,
    active: false,
    updatedAt: now,
  }), 'application/json');
  return { result: next };
}