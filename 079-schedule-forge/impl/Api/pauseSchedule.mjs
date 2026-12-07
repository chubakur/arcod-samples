export async function pauseSchedule(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const id = String(input.scheduleId || '');
  const schedule = await io.fetch('Schedule', id);
  if (!schedule) return { error: 'NotFound' };
  if (schedule.ownerId !== actor.id) return { error: 'Forbidden' };
  const now = new Date().toISOString();
  await io.update('Schedule', id, { paused: true, phase: 'paused', updatedAt: now });
  return { result: { id, name: schedule.name, rule: schedule.rule, nextAt: schedule.nextAt } };
}
