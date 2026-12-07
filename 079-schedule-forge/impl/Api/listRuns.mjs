export async function listRuns(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const scheduleId = String(input.scheduleId || '');
  const schedule = await io.fetch('Schedule', scheduleId);
  if (!schedule) return { error: 'NotFound' };
  if (schedule.ownerId !== actor.id) return { error: 'Forbidden' };
  const page = await io.find('ScheduleRun', {
    where: { scheduleId },
    order: 'startedAt desc',
    limit: 50,
  });
  return { result: page.items };
}
