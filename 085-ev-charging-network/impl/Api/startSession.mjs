// The station row is taken with one conditional UPDATE, not a read-then-write
// and not a kv claim: io.claim has no matching release (#new), so a denial
// would hold the connector for the claim TTL. updateWhere is atomic on SQL and
// the stop path simply sets status back to available.
export async function startSession(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const stationId = String(input.stationId || '');
  const meterStart = Number(input.meterStart || 0);
  const roamingToken = String(input.roamingToken || '');
  if (!stationId || !roamingToken) return { error: 'Invalid' };
  if (!Number.isInteger(meterStart) || meterStart < 0) return { error: 'Invalid' };

  const station = await io.fetch('Station', stationId);
  if (!station) return { error: 'NotFound' };
  if (String(station.status) !== 'available') return { error: 'Conflict' };

  let reply = null;
  try {
    reply = await io.remote('Roaming', 'authorize', { driverToken: roamingToken, stationId });
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const status = Number((reply && reply.status) || 0);
  const body = (reply && reply.body) || {};
  if (status === 403 || status === 401) return { error: 'Forbidden' };
  if (status < 200 || status >= 300) return { error: 'Unavailable' };
  if (!body.allowed) return { error: 'Forbidden' };

  const driverId = String(body.driverId || '');
  const driverEmail = String(body.driverEmail || '');
  if (!driverId) return { error: 'Unavailable' };

  const now = new Date().toISOString();
  const taken = await io.updateWhere(
    'Station',
    { id: stationId, status: 'available' },
    { status: 'charging', updatedAt: now },
  );
  if (!taken || Number(taken.updated) === 0) return { error: 'Conflict' };

  const id = await io.new();
  await io.insert('Session', {
    id,
    stationId,
    operatorId: String(station.operatorId),
    startedBy: String(actor.id),
    driverId,
    driverEmail,
    meterStart,
    meterEnd: 0,
    energyWh: 0,
    durationSec: 0,
    priceCents: 0,
    status: 'active',
    auditVerdict: '',
    auditNotes: '',
    auditKey: '',
    manifestKey: '',
    createdAt: now,
    endedAt: null,
  });
  return { result: { id, stationId, status: 'active', energyWh: 0, priceCents: 0 } };
}
