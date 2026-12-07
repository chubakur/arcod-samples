// The collector closes the run with counts, not with a wall clock. Node writes
// the run row and one summary object that the Python analyst reads, so the
// report is computed from durable facts instead of a queue message.
export async function completeRun(input, io) {
  const runId = String(input.runId || '');
  if (!runId) return { result: { updated: false } };
  const run = await io.fetch('ScheduleRun', runId);
  if (!run) return { result: { updated: false } };
  const schedule = await io.fetch('Schedule', String(run.scheduleId || ''));

  const ok = Number(input.ok || 0);
  const failed = Number(input.failed || 0);
  const attempts = Number(input.attempts || 0);
  const batchCount = ok + failed;
  const phase = failed > 0 ? 'failed' : 'delivered';
  const qualityPct = batchCount > 0 ? Math.round((ok * 100) / batchCount) : 0;
  const now = new Date().toISOString();

  await io.update('ScheduleRun', runId, {
    phase,
    batchCount,
    okBatches: ok,
    failedBatches: failed,
    attempts,
    qualityPct,
    finishedAt: now,
    error: failed > 0 ? 'gateway rejected ' + String(failed) + ' batch(es)' : '',
  });

  if (schedule) {
    const streak = failed > 0 ? Number(schedule.failStreak || 0) + 1 : 0;
    await io.update('Schedule', schedule.id, {
      failStreak: streak,
      paused: streak >= 3 ? true : Boolean(schedule.paused),
      phase: streak >= 3 ? 'paused_after_failures' : schedule.phase,
      updatedAt: now,
    });
  }

  const page = await io.find('DeliveryBatch', { where: { runId }, order: 'index asc', limit: 100 });
  const summary = {
    runId,
    scheduleId: run.scheduleId,
    phase,
    batchCount,
    okBatches: ok,
    failedBatches: failed,
    attempts,
    payloadBytes: Number(run.payloadBytes || 0),
    batches: (page.items || []).map((batch) => ({
      index: Number(batch.index || 0),
      phase: batch.phase,
      attempts: Number(batch.attempts || 0),
      httpStatus: Number(batch.httpStatus || 0),
      bytes: Number(batch.bytes || 0),
    })),
    at: now,
  };
  const summaryKey = 'runs/' + runId + '/summary.json';
  await io.blobPut(summaryKey, JSON.stringify(summary), 'application/json');
  await io.queuePublish('report_requested', { runId, summaryKey });

  if (failed > 0) {
    const email = schedule ? String(schedule.ownerEmail || '') : '';
    if (email) {
      await io.mailSend({
        from: 'scheduler@forge.test',
        to: email,
        subject: 'Run failed: ' + String(batchCount) + ' batch(es)',
        text: 'Run ' + runId + ' closed as ' + phase + ' after ' + String(attempts)
          + ' attempt(s); ' + String(failed) + ' batch(es) were rejected.'
          + String.fromCharCode(10),
      });
    }
  }
  return { result: { updated: true, phase, qualityPct } };
}
