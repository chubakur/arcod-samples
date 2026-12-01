// The CSV is the exact object the Go banker produced; a draft or blocked run
// has no payment file yet.
export async function bankFile(input, io) {
  const runId = String(input.runId || '').trim();
  if (!runId) return { error: 'NotFound' };
  const run = await io.fetch('PayRun', runId);
  if (!run) return { error: 'NotFound' };
  if (run.phase !== 'paid' || !run.bankKey) return { error: 'Conflict' };
  const bytes = await io.blobGetBytes(run.bankKey);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}
