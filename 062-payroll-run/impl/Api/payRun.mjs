export async function payRun(input, io) {
  const runId = String(input.runId || '').trim();
  if (!runId) return { error: 'NotFound' };
  const row = await io.fetch('PayRun', runId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
