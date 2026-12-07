export async function getRun(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const run = await io.fetch('ScheduleRun', String(input.runId || ''));
  if (!run) return { error: 'NotFound' };
  if (run.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: run };
}
