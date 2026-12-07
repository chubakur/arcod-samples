// The Go consumer screened the counter batch; this job folds the summary into
// the run and sends the shift report. Retries are harmless: a screened batch
// is skipped, and the counters are updated only from the uploaded phase.
export async function finalizeBatch(input, io) {
  const batchId = String(input.batchId || '');
  if (!batchId) return { result: { updated: false } };
  const batch = await io.fetch('Batch', batchId);
  if (!batch) return { result: { updated: false } };
  if (batch.phase === 'screened') return { result: { updated: false, duplicated: true } };

  const runId = String(input.runId || batch.runId);
  const lines = Number(input.lines || 0);
  const goodQty = Number(input.goodQty || 0);
  const scrapQty = Number(input.scrapQty || 0);
  const downtimeSeconds = Number(input.downtimeSeconds || 0);
  const anomalies = Number(input.anomalies || 0);
  const now = new Date().toISOString();

  await io.update('Batch', batchId, {
    lines,
    goodQty,
    scrapQty,
    downtimeSeconds,
    anomalies,
    phase: 'screened',
    updatedAt: now,
  });
  if (runId) {
    await io.updateWhere('Run', { id: runId }, {
      goodQty: { inc: goodQty },
      scrapQty: { inc: scrapQty },
      downtimeSeconds: { inc: downtimeSeconds },
      updatedAt: now,
    });
  }

  await io.mailSend({
    from: 'mes@factory.test',
    to: 'shift-lead@factory.test',
    subject: 'Batch ' + batchId + ' screened' + (anomalies > 0 ? ' with anomalies' : ''),
    text: 'Batch: ' + batchId + String.fromCharCode(10)
      + 'Run: ' + runId + String.fromCharCode(10)
      + 'Lines: ' + lines + String.fromCharCode(10)
      + 'Good: ' + goodQty + ', scrap: ' + scrapQty + String.fromCharCode(10)
      + 'Downtime: ' + downtimeSeconds + ' s' + String.fromCharCode(10)
      + 'Anomalies: ' + anomalies + String.fromCharCode(10),
  });
  return { result: { updated: true, anomalies } };
}
