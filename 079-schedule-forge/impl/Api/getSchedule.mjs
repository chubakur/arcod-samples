export async function getSchedule(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const schedule = await io.fetch('Schedule', String(input.scheduleId || ''));
  if (!schedule) return { error: 'NotFound' };
  if (schedule.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: schedule };
}
