// The partner does not know our session id. The door sends the manifests of
// the station's closed sessions; Python picks the one whose energy fits.
export async function receiveCdr(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!actor.admin && !roles.includes('partner')) return { error: 'Forbidden' };

  const externalId = String(input.externalId || '').trim();
  const stationId = String(input.stationId || '');
  const energyWh = Number(input.energyWh || 0);
  const amountCents = Number(input.amountCents || 0);
  if (externalId.length < 3 || !stationId) return { error: 'Invalid' };
  if (!Number.isInteger(energyWh) || energyWh <= 0) return { error: 'Invalid' };
  if (!Number.isInteger(amountCents) || amountCents < 0) return { error: 'Invalid' };

  const station = await io.fetch('Station', stationId);
  if (!station) return { error: 'NotFound' };
  const seen = await io.find('Cdr', { where: { externalId }, limit: 1 });
  if (((seen && seen.items) || []).length > 0) return { error: 'Conflict' };

  const page = await io.find('Session', {
    where: { stationId, status: { in: ['completed', 'settled', 'review'] } },
    limit: 20,
  });
  const candidateKeys = ((page && page.items) || [])
    .map((row) => String(row.manifestKey || ''))
    .filter((key) => key !== '');

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Cdr', {
    id,
    externalId,
    stationId,
    sessionId: '',
    energyWh,
    amountCents,
    status: 'pending',
    note: '',
    createdAt: now,
  });
  await io.queuePublish('cdr_received', {
    cdrId: id,
    stationId,
    energyWh,
    amountCents,
    candidateKeys,
  });
  return { result: { id, externalId, status: 'pending' } };
}
