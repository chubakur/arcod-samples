// Creates the SQL contract, checks the hall's remaining power capacity and
// writes the JSON snapshot to S3 for the Go metering consumer.
export async function createContract(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('customer')) return { error: 'Forbidden' };
  const customerId = String(actor.id || '');
  const code = String(input.code || '').trim().toUpperCase();
  const hallId = String(input.hallId || '').trim();
  const racks = Number(input.racks);
  const contractedKw = Number(input.contractedKw);
  if (!/^[A-Z0-9-]{4,40}$/.test(code)) return { error: 'Invalid' };
  if (!hallId) return { error: 'Invalid' };
  if (!Number.isInteger(racks) || racks < 1 || racks > 100) return { error: 'Invalid' };
  if (!Number.isInteger(contractedKw) || contractedKw < 1 || contractedKw > 10000) return { error: 'Invalid' };

  const hall = await io.fetch('Hall', hallId);
  if (!hall) return { error: 'NotFound' };
  const duplicate = await io.find('Contract', { where: { code }, limit: 1 });
  const duplicateRows = Array.isArray(duplicate) ? duplicate : ((duplicate && duplicate.items) || []);
  if (duplicateRows.length > 0) return { error: 'Conflict' };

  const used = Number(await io.aggregate('Contract', {
    field: 'contractedKw',
    op: 'sum',
    where: { hallId },
  }) || 0);
  if (used + contractedKw > Number(hall.capacityKw || 0)) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    hallId,
    hallName: String(hall.name || ''),
    region: String(hall.region || ''),
    customerId,
    customerEmail: String(actor.email || '').toLowerCase(),
    code,
    racks,
    contractedKw,
    state: 'active',
    severity: 'none',
    peakWatts: 0,
    totalEnergyWh: 0,
    totalOverageWh: 0,
    totalChargeCents: 0,
    batches: 0,
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Contract', row);
  const snapshot = {
    id,
    customerId,
    customerEmail: row.customerEmail,
    code,
    hallId,
    hallName: row.hallName,
    region: row.region,
    contractedKw,
    racks,
    state: 'active',
  };
  await io.blobPut('contracts/' + id + '.json', JSON.stringify(snapshot), 'application/json');
  return { result: row };
}
