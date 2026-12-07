// The report is a real JSON file from S3, not a JSON object that wraps a
// stringified report.
export async function downloadReport(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const run = await io.fetch('ScheduleRun', String(input.runId || ''));
  if (!run) return { error: 'NotFound' };
  if (run.ownerId !== actor.id) return { error: 'Forbidden' };
  if (!run.reportKey) return { error: 'Conflict' };
  const bytes = await io.blobGetBytes(run.reportKey);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}
