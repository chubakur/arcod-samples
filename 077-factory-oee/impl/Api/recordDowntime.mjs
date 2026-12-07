export async function recordDowntime(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const runId = String(input.runId || '');
  const reason = String(input.reason || '').trim();
  const minutes = Number(input.minutes);
  if (!runId || !reason) return { error: 'Invalid' };
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 1440) return { error: 'Invalid' };

  const run = await io.fetch('Run', runId);
  if (!run) return { error: 'NotFound' };
  if (run.phase !== 'running') return { error: 'Invalid' };

  const now = new Date().toISOString();
  const id = await io.new();
  await io.insert('Downtime', {
    id,
    runId,
    machineId: run.machineId,
    reason,
    minutes,
    createdAt: now,
  });
  const moved = await io.updateWhere('Run', { id: runId }, {
    downtimeSeconds: { inc: minutes * 60 },
    updatedAt: now,
  });
  return {
    result: {
      id,
      downtimeSeconds: Number((moved && moved.record && moved.record.downtimeSeconds) || 0),
    },
  };
}
