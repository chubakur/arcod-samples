// Admin registers a wagon in the fleet. fleet.json is rewritten from SQL so
// the Go Allocator sees the whole pool.
function rwRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function registerWagon(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const wagonNo = String(input.wagonNo || '').trim().toUpperCase();
  const wagonType = String(input.wagonType || '').trim().toLowerCase();
  const capacityTons = Number(input.capacityTons);
  const types = ['boxcar', 'hopper', 'tank', 'platform'];
  if (!/^WGN-[0-9]{4}$/.test(wagonNo)) return { error: 'Invalid' };
  if (!types.includes(wagonType)) return { error: 'Invalid' };
  if (!Number.isInteger(capacityTons) || capacityTons < 10 || capacityTons > 80) return { error: 'Invalid' };
  const duplicate = rwRows(await io.find('Wagon', { where: { wagonNo }, limit: 1 }));
  if (duplicate.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    wagonNo,
    wagonType,
    capacityTons,
    active: true,
    trips: 0,
    createdAt: now,
  };
  await io.insert('Wagon', row);
  const all = rwRows(await io.find('Wagon', { where: {}, limit: 500 }))
    .sort((a, b) => String(a.wagonNo || '').localeCompare(String(b.wagonNo || '')));
  await io.blobPut('fleet.json', JSON.stringify({
    wagons: all.map((w) => ({
      wagonNo: w.wagonNo,
      wagonType: w.wagonType,
      capacityTons: w.capacityTons,
      active: w.active !== false,
    })),
    updatedAt: now,
  }), 'application/json');
  return { result: row };
}
