// Manual runs bypass nextAt and the pause flag; the clock stays untouched.
export async function triggerSchedule(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const id = String(input.scheduleId || '');
  const schedule = await io.fetch('Schedule', id);
  if (!schedule) return { error: 'NotFound' };
  if (schedule.ownerId !== actor.id) return { error: 'Forbidden' };

  const now = new Date().toISOString();
  const runId = await io.new();
  await io.insert('ScheduleRun', {
    id: runId,
    scheduleId: id,
    ownerId: actor.id,
    phase: 'queued',
    batchCount: 0,
    okBatches: 0,
    failedBatches: 0,
    attempts: 0,
    payloadBytes: Number(schedule.datasetBytes || 0),
    qualityPct: 0,
    reportKey: '',
    startedAt: now,
    finishedAt: '',
    error: '',
  });
  await io.updateWhere('Schedule', { id }, {
    runCount: { inc: 1 },
    lastRunAt: now,
    updatedAt: now,
  });
  await io.queuePublish('run_requested', {
    runId,
    scheduleId: id,
    datasetKey: schedule.datasetKey,
    batchSize: Number(schedule.batchSize || 50),
    channel: schedule.channel,
    maxAttempts: Number(schedule.maxAttempts || 1),
    at: now,
  });
  return { result: { id: runId, scheduleId: id, phase: 'queued' } };
}
