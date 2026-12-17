// Creates a queued slot request, snapshots it to S3 and wakes Go Capacity.
// The kv claim is a fast duplicate gate; the composite unique is the source
// of truth.
export async function submitRequest(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('airline')) return { error: 'Forbidden' };
  const seasonId = String(input.seasonId || '').trim();
  const flightNumber = String(input.flightNumber || '').trim().toUpperCase();
  const hour = Number(input.hour);
  const requestedSlots = Number(input.requestedSlots);
  if (!seasonId) return { error: 'Invalid' };
  if (!/^[A-Z0-9]{2}[0-9]{1,4}$/.test(flightNumber)) return { error: 'Invalid' };
  if (!Number.isInteger(hour) || hour < 0 || hour > 23) return { error: 'Invalid' };
  if (!Number.isInteger(requestedSlots) || requestedSlots < 1 || requestedSlots > 4) return { error: 'Invalid' };
  const airline = await io.fetch('Airline', String(actor.id || ''));
  if (!airline) return { error: 'NotFound' };
  const season = await io.fetch('Season', seasonId);
  if (!season) return { error: 'NotFound' };
  if (String(season.state || '') !== 'open') return { error: 'Conflict' };
  const claimKey = 'slotreq:' + seasonId + ':' + String(actor.id || '') + ':' + flightNumber;
  const won = await io.claim(claimKey, 2592000);
  if (!won) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const priority = Number(airline.historySlots || 0) > 0 ? 'grandfather' : 'new';
  const requestKey = 'requests/' + id + '.json';
  const snapshot = {
    requestId: id,
    seasonId,
    airportId: String(season.airportId || ''),
    airportCode: String(season.airportCode || ''),
    airlineId: String(actor.id || ''),
    airlineEmail: String(actor.email || '').toLowerCase(),
    airlineCode: String(airline.code || ''),
    flightNumber,
    hour,
    requestedSlots,
    priority,
    historySlots: Number(airline.historySlots || 0),
  };
  await io.blobPut(requestKey, JSON.stringify(snapshot), 'application/json');
  const row = {
    id,
    seasonId,
    airportId: snapshot.airportId,
    airportCode: snapshot.airportCode,
    airlineId: snapshot.airlineId,
    airlineEmail: snapshot.airlineEmail,
    airlineCode: snapshot.airlineCode,
    flightNumber,
    hour,
    requestedSlots,
    priority,
    state: 'queued',
    grantedSlots: 0,
    allocationStatus: '',
    reason: '',
    runway: '',
    slotCode: '',
    chargeCents: 0,
    checkedKey: '',
    allocationKey: '',
    csvKey: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('SlotRequest', row);
  await io.queuePublish('slot_requested', { requestId: id, seasonId, requestKey });
  return { result: { requestId: id, requestKey, hour, requestedSlots } };
}
