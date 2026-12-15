const createFeederVoltages = [10, 35, 110, 220];

function createFeederView(row) {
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

function createFeederRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function createFeeder(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('engineer')) return { error: 'Forbidden' };
  const code = String(input.code || '').trim().toUpperCase();
  const substation = String(input.substation || '').trim();
  const voltageKv = Number(input.voltageKv);
  const capacityMw = Number(input.capacityMw);
  const loadMw = Number(input.loadMw);
  if (!code || !substation) return { error: 'Invalid' };
  if (!Number.isInteger(voltageKv) || !createFeederVoltages.includes(voltageKv)) return { error: 'Invalid' };
  if (!Number.isInteger(capacityMw) || capacityMw <= 0 || capacityMw > 1000) return { error: 'Invalid' };
  if (!Number.isInteger(loadMw) || loadMw < 0 || loadMw >= capacityMw) return { error: 'Invalid' };
  const existing = createFeederRowsOf(await io.find('Feeder', { where: { code }, limit: 1 }));
  if (existing.length > 0) return { error: 'Conflict' };
  const feeder = {
    id: await io.new(),
    code,
    substation,
    voltageKv,
    capacityMw,
    loadMw,
    state: 'active',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Feeder', feeder);
  return { result: createFeederView(feeder) };
}
