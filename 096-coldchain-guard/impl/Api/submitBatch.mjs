// Validates the NDJSON segment, stores it in S3 and wakes the Go Ingest
// consumer. The batch is queued; the Node job will fence it after assessment.
export async function submitBatch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('logistics')) return { error: 'Forbidden' };
  const shipmentId = String(input.shipmentId || '').trim();
  const sensorId = String(input.sensorId || '').trim();
  const raw = String(input.readings || '');
  if (!shipmentId) return { error: 'Invalid' };
  if (!/^[A-Za-z0-9-]{3,40}$/.test(sensorId)) return { error: 'Invalid' };
  const shipment = await io.fetch('Shipment', shipmentId);
  if (!shipment) return { error: 'NotFound' };
  if (String(shipment.siteId) !== String(actor.id || '')) return { error: 'Forbidden' };
  if (raw.length < 2 || raw.length > 200000) return { error: 'Invalid' };

  const lines = raw.split(/\r?\n/).map((line) => line.trim()).filter((line) => line.length > 0);
  if (lines.length < 1 || lines.length > 500) return { error: 'Invalid' };
  for (const line of lines) {
    let item = null;
    try { item = JSON.parse(line); } catch (error) { return { error: 'Invalid' }; }
    if (!item || !Number.isInteger(Number(item.tempX10)) || !Number.isInteger(Number(item.minutes))) {
      return { error: 'Invalid' };
    }
    if (Number(item.minutes) < 1 || Number(item.minutes) > 1440) return { error: 'Invalid' };
  }

  const id = await io.new();
  const now = new Date().toISOString();
  const batchKey = 'readings/' + id + '.ndjson';
  await io.blobPut(batchKey, lines.join('\n') + '\n', 'text/plain');
  await io.insert('Batch', {
    id,
    shipmentId,
    sensorId,
    readings: lines.length,
    minTempX10: 0,
    maxTempX10: 0,
    excursionMinutes: 0,
    limitMinX10: Number(shipment.minTempX10),
    limitMaxX10: Number(shipment.maxTempX10),
    units: Number(shipment.units),
    state: 'queued',
    lostUnits: 0,
    severity: 'none',
    summaryKey: '',
    csvKey: '',
    createdAt: now,
    updatedAt: now,
  });
  await io.queuePublish('reading_batch', {
    batchId: id,
    shipmentId,
    sensorId,
    batchKey,
  });
  return { result: { batchId: id, batchKey, readings: lines.length } };
}
