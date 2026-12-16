// Validates the NDJSON PDU segment, stores it in S3 and wakes the Go Metering
// consumer. The batch is queued; the Node job fences it after settlement.
export async function submitBatch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('customer')) return { error: 'Forbidden' };
  const contractId = String(input.contractId || '').trim();
  const pduId = String(input.pduId || '').trim();
  const raw = String(input.readings || '');
  if (!contractId) return { error: 'Invalid' };
  if (!/^[A-Za-z0-9-]{3,40}$/.test(pduId)) return { error: 'Invalid' };
  const contract = await io.fetch('Contract', contractId);
  if (!contract) return { error: 'NotFound' };
  if (String(contract.customerId || '') !== String(actor.id || '')) return { error: 'Forbidden' };
  if (String(contract.state || '') === 'invoiced') return { error: 'Conflict' };
  if (raw.length < 2 || raw.length > 200000) return { error: 'Invalid' };

  const lines = raw.split(/\r?\n/).map((line) => line.trim()).filter((line) => line.length > 0);
  if (lines.length < 1 || lines.length > 500) return { error: 'Invalid' };
  for (const line of lines) {
    let item = null;
    try { item = JSON.parse(line); } catch (error) { return { error: 'Invalid' }; }
    if (!item || !Number.isInteger(Number(item.watts)) || !Number.isInteger(Number(item.minutes))) {
      return { error: 'Invalid' };
    }
    if (Number(item.watts) < 0 || Number(item.watts) > 1000000) return { error: 'Invalid' };
    if (Number(item.minutes) < 1 || Number(item.minutes) > 1440) return { error: 'Invalid' };
  }

  const id = await io.new();
  const now = new Date().toISOString();
  const batchKey = 'pdu/' + id + '.ndjson';
  await io.blobPut(batchKey, lines.join('\n') + '\n', 'text/plain');
  await io.insert('Batch', {
    id,
    contractId,
    pduId,
    readings: lines.length,
    peakWatts: 0,
    energyWh: 0,
    overageWh: 0,
    overLimitMinutes: 0,
    contractedKw: Number(contract.contractedKw),
    state: 'queued',
    severity: 'none',
    chargeCents: 0,
    summaryKey: '',
    csvKey: '',
    createdAt: now,
    updatedAt: now,
  });
  await io.queuePublish('reading_batch', {
    batchId: id,
    contractId,
    pduId,
    batchKey,
  });
  return { result: { batchId: id, batchKey, readings: lines.length } };
}
