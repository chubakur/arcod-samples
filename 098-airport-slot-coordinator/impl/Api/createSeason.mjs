// Opens a slot season for an airport and snapshots its capacity and curfew
// to S3 for the Go capacity consumer.
export async function createSeason(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('coordinator') && !roles.includes('admin')) return { error: 'Forbidden' };
  const airportId = String(input.airportId || '').trim();
  const code = String(input.code || '').trim().toUpperCase();
  const startDate = String(input.startDate || '').trim();
  const endDate = String(input.endDate || '').trim();
  if (!airportId) return { error: 'Invalid' };
  if (!/^[SW][0-9]{2}$/.test(code)) return { error: 'Invalid' };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(startDate) || !/^\d{4}-\d{2}-\d{2}$/.test(endDate)) return { error: 'Invalid' };
  if (startDate >= endDate) return { error: 'Invalid' };
  const airport = await io.fetch('Airport', airportId);
  if (!airport) return { error: 'NotFound' };
  const duplicate = await io.find('Season', { where: { airportId, code }, limit: 1 });
  const dupRows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (dupRows.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    airportId,
    airportCode: String(airport.code || ''),
    code,
    startDate,
    endDate,
    capacityPerHour: Number(airport.capacityPerHour || 0),
    curfewStart: Number(airport.curfewStart || 0),
    curfewEnd: Number(airport.curfewEnd || 0),
    state: 'open',
    requests: 0,
    grantedSlots: 0,
    waitlisted: 0,
    rejected: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Season', row);
  const snapshot = {
    id,
    airportId,
    airportCode: row.airportCode,
    code,
    startDate,
    endDate,
    capacityPerHour: row.capacityPerHour,
    curfewStart: row.curfewStart,
    curfewEnd: row.curfewEnd,
    state: 'open',
  };
  await io.blobPut('seasons/' + id + '.json', JSON.stringify(snapshot), 'application/json');
  return { result: row };
}
