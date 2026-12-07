export async function run(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const runId = String(input.runId || '');
  if (!runId) return { error: 'Invalid' };
  const row = await io.fetch('Run', runId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
