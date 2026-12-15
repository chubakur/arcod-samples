function feederReadView(row) {
  return {
    id: String(row.id),
    code: String(row.code),
    substation: String(row.substation),
    voltageKv: Number(row.voltageKv || 0),
    capacityMw: Number(row.capacityMw || 0),
    loadMw: Number(row.loadMw || 0),
    state: String(row.state),
    createdAt: String(row.createdAt),
  };
}

export async function feeder(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('applicant') && !roles.includes('engineer') && !roles.includes('regulator')) {
    return { error: 'Forbidden' };
  }
  const feederId = String(input.feederId || '');
  const row = await io.fetch('Feeder', feederId);
  if (!row) return { error: 'NotFound' };
  return { result: feederReadView(row) };
}
