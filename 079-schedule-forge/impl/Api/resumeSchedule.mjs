export async function resumeSchedule(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const id = String(input.scheduleId || '');
  const schedule = await io.fetch('Schedule', id);
  if (!schedule) return { error: 'NotFound' };
  if (schedule.ownerId !== actor.id) return { error: 'Forbidden' };
  const now = new Date().toISOString();
  // A resumed schedule is due now, not at the stale nextAt from before pausing.
  await io.update('Schedule', id, { paused: false, phase: 'active', nextAt: now, updatedAt: now });
  return { result: { id, name: schedule.name, rule: schedule.rule, nextAt: now } };
}
