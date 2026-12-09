// The meter delta is the bill. The row is closed, the claim released, the
// manifest written and only then is the Go auditor woken: a fast consumer must
// never see a manifest that the SQL row has not accepted yet.
export async function stopSession(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const sessionId = String(input.sessionId || '');
  const meterEnd = Number(input.meterEnd || 0);
  if (!sessionId) return { error: 'NotFound' };
  if (!Number.isInteger(meterEnd)) return { error: 'Invalid' };

  const session = await io.fetch('Session', sessionId);
  if (!session) return { error: 'NotFound' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (String(session.startedBy) !== String(actor.id) && !actor.admin && !roles.includes('operator')) {
    return { error: 'Forbidden' };
  }
  if (String(session.status) !== 'active') return { error: 'Conflict' };
  const meterStart = Number(session.meterStart || 0);
  if (meterEnd <= meterStart) return { error: 'Invalid' };

  const station = await io.fetch('Station', String(session.stationId));
  if (!station) return { error: 'NotFound' };

  const energyWh = meterEnd - meterStart;
  const startedMs = Date.parse(String(session.createdAt));
  const nowMs = Date.now();
  const durationSec = Math.max(1, Math.floor((nowMs - (Number.isFinite(startedMs) ? startedMs : nowMs)) / 1000));
  const priceCents = Math.round((energyWh * Number(station.priceCentsPerKwh || 0)) / 1000);
  const now = new Date().toISOString();
  const manifestKey = 'sessions/' + sessionId + '.json';
  const manifest = {
    id: sessionId,
    stationId: String(session.stationId),
    operatorId: String(session.operatorId),
    driverId: String(session.driverId),
    driverEmail: String(session.driverEmail),
    meterStart,
    meterEnd,
    energyWh,
    durationSec,
    priceCents,
    priceCentsPerKwh: Number(station.priceCentsPerKwh || 0),
    powerKw: Number(station.powerKw || 0),
    startedAt: String(session.createdAt),
    endedAt: now,
  };

  await io.update('Session', sessionId, {
    meterEnd,
    energyWh,
    durationSec,
    priceCents,
    status: 'completed',
    manifestKey,
    endedAt: now,
  });
  await io.update('Station', String(session.stationId), { status: 'available', updatedAt: now });
  await io.blobPut(manifestKey, JSON.stringify(manifest), 'application/json');
  await io.queuePublish('session_stopped', {
    sessionId,
    stationId: String(session.stationId),
    operatorId: String(session.operatorId),
    powerKw: Number(station.powerKw || 0),
    durationSec,
    energyWh,
    meterStart,
    meterEnd,
    manifestKey,
  });
  await io.olapAppend('EnergyEvent', {
    sessionId,
    stationId: String(session.stationId),
    operatorId: String(session.operatorId),
    period: now.slice(0, 7),
    energyWh,
    priceCents,
    occurredAt: now,
  });
  return { result: { id: sessionId, stationId: String(session.stationId), status: 'completed', energyWh, priceCents } };
}
