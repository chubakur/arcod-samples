// Samples travel as one S3 object. Python reads that object and never needs
// the SQL entity or a DTO table, which keeps one SQL writer in the system.
export async function recordInspection(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const runId = String(input.runId || '');
  const raw = Array.isArray(input.measurements) ? input.measurements : [];
  const measurements = raw.map((value) => Number(value));
  const usl = Number(input.usl);
  const lsl = Number(input.lsl);
  if (!runId || measurements.length < 5 || measurements.length > 200) return { error: 'Invalid' };
  if (!measurements.every((value) => Number.isFinite(value))) return { error: 'Invalid' };
  if (!Number.isFinite(usl) || !Number.isFinite(lsl) || usl <= lsl) return { error: 'Invalid' };

  const run = await io.fetch('Run', runId);
  if (!run) return { error: 'NotFound' };

  const now = new Date().toISOString();
  const id = await io.new();
  const sourceKey = 'inspections/' + id + '.json';
  await io.blobPut(sourceKey, JSON.stringify({ inspectionId: id, runId, measurements, usl, lsl }), 'application/json');

  await io.insert('Inspection', {
    id,
    runId,
    sourceKey,
    sampleSize: measurements.length,
    mean: 0,
    stdev: 0,
    cp: 0,
    cpk: 0,
    verdict: 'pending',
    reportKey: '',
    phase: 'requested',
    createdAt: now,
    updatedAt: now,
  });
  await io.queuePublish('inspection_recorded', {
    inspectionId: id,
    runId,
    sourceKey,
    sampleSize: measurements.length,
    at: now,
  });
  return { result: { id, phase: 'requested', sampleSize: measurements.length } };
}
