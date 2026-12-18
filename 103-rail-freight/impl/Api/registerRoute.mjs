// Admin publishes a rail route with its wagon type, wagon count and axle load
// limits. The snapshot in routes/<code>.json is read by the Go Allocator.
function rrRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function registerRoute(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const code = String(input.code || '').trim().toUpperCase();
  const originStation = String(input.originStation || '').trim();
  const destinationStation = String(input.destinationStation || '').trim();
  const distanceKm = Number(input.distanceKm);
  const allowedWagonType = String(input.allowedWagonType || '').trim().toLowerCase();
  const maxWagons = Number(input.maxWagons);
  const maxTonsPerWagon = Number(input.maxTonsPerWagon);
  const types = ['boxcar', 'hopper', 'tank', 'platform'];
  if (!/^RT-[0-9]{3}$/.test(code)) return { error: 'Invalid' };
  if (originStation.length < 2 || originStation.length > 80) return { error: 'Invalid' };
  if (destinationStation.length < 2 || destinationStation.length > 80) return { error: 'Invalid' };
  if (originStation.toLowerCase() === destinationStation.toLowerCase()) return { error: 'Invalid' };
  if (!Number.isInteger(distanceKm) || distanceKm < 50 || distanceKm > 15000) return { error: 'Invalid' };
  if (!types.includes(allowedWagonType)) return { error: 'Invalid' };
  if (!Number.isInteger(maxWagons) || maxWagons < 1 || maxWagons > 60) return { error: 'Invalid' };
  if (!Number.isInteger(maxTonsPerWagon) || maxTonsPerWagon < 10 || maxTonsPerWagon > 80) return { error: 'Invalid' };
  const duplicate = rrRows(await io.find('Route', { where: { code }, limit: 1 }));
  if (duplicate.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    code,
    originStation,
    destinationStation,
    distanceKm,
    allowedWagonType,
    maxWagons,
    maxTonsPerWagon,
    active: true,
    requests: 0,
    invoiced: 0,
    shippedTons: 0,
    billedCents: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Route', row);
  await io.blobPut('routes/' + code + '.json', JSON.stringify({
    code,
    originStation,
    destinationStation,
    distanceKm,
    allowedWagonType,
    maxWagons,
    maxTonsPerWagon,
    active: true,
    updatedAt: now,
  }), 'application/json');
  return { result: row };
}
