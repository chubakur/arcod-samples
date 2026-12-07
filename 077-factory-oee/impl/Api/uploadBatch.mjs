// The counter batch is one NDJSON object in S3. The queue carries the pointer,
// so a retry moves a key, not a megabyte of samples.
export async function uploadBatch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const runId = String(input.runId || '');
  const payload = String(input.payload || '');
  if (!runId || !payload) return { error: 'Invalid' };

  const run = await io.fetch('Run', runId);
  if (!run) return { error: 'NotFound' };
  if (run.phase !== 'running') return { error: 'Invalid' };

  const lines = payload.split(String.fromCharCode(10)).map((line) => line.trim()).filter(Boolean);
  if (lines.length < 3 || lines.length > 5000) return { error: 'Invalid' };
  for (const line of lines) {
    try {
      JSON.parse(line);
    } catch (error) {
      return { error: 'Invalid' };
    }
  }

  const now = new Date().toISOString();
  const id = await io.new();
  const blobKey = 'batches/' + id + '.ndjson';
  await io.blobPut(blobKey, lines.join(String.fromCharCode(10)) + String.fromCharCode(10), 'application/x-ndjson');

  await io.insert('Batch', {
    id,
    runId,
    machineId: run.machineId,
    blobKey,
    lines: lines.length,
    goodQty: 0,
    scrapQty: 0,
    downtimeSeconds: 0,
    anomalies: 0,
    phase: 'uploaded',
    createdAt: now,
    updatedAt: now,
  });
  await io.queuePublish('batch_uploaded', {
    batchId: id,
    runId,
    machineId: String(run.machineId),
    blobKey,
    at: now,
  });
  return { result: { id, phase: 'uploaded', blobKey } };
}
