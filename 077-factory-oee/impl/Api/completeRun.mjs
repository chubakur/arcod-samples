// Completion closes the shift and asks for the OEE rollup. The row is
// idempotent: a second completion returns the run, it does not double count.
export async function completeRun(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const runId = String(input.runId || '');
  const goodQty = Number(input.goodQty);
  const scrapQty = Number(input.scrapQty);
  if (!runId) return { error: 'Invalid' };
  if (!Number.isInteger(goodQty) || goodQty < 0 || !Number.isInteger(scrapQty) || scrapQty < 0) return { error: 'Invalid' };

  const run = await io.fetch('Run', runId);
  if (!run) return { error: 'NotFound' };
  if (run.phase === 'completed') return { result: { id: runId, phase: 'completed' } };

  const now = new Date().toISOString();
  await io.update('Run', runId, {
    goodQty,
    scrapQty,
    phase: 'completed',
    endedAt: now,
    updatedAt: now,
  });
  await io.updateWhere('WorkOrder', { id: run.workOrderId }, {
    producedQty: { inc: goodQty },
    scrapQty: { inc: scrapQty },
    phase: 'completed',
    updatedAt: now,
  });
  const period = String(run.startedAt || now).slice(0, 7);
  await io.queuePublish('oee_requested', { period, at: now });
  return { result: { id: runId, phase: 'completed' } };
}
