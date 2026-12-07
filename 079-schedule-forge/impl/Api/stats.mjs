export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const schedules = await io.count('Schedule', { where: { ownerId: actor.id } });
  const active = await io.count('Schedule', { where: { ownerId: actor.id, paused: false } });
  const page = await io.find('ScheduleRun', {
    where: { ownerId: actor.id },
    order: 'startedAt desc',
    limit: 500,
  });
  let delivered = 0;
  let failed = 0;
  let batches = 0;
  let retried = 0;
  for (const run of page.items || []) {
    if (run.phase === 'delivered') delivered += 1;
    if (run.phase === 'failed') failed += 1;
    const count = Number(run.batchCount || 0);
    batches += count;
    retried += Math.max(0, Number(run.attempts || 0) - count);
  }
  const runs = (page.items || []).length;
  const qualityPct = runs > 0 ? Math.round((delivered * 100) / runs) : 0;
  return { result: { schedules, active, runs, delivered, failed, batches, retriedBatches: retried, qualityPct } };
}
