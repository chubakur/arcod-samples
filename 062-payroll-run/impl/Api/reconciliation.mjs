// The Go consumer writes "state:lines:mismatched" under the same msg: prefix
// the Node kv facade uses.
export async function reconciliation(input, io) {
  const runId = String(input.runId || '').trim();
  if (!runId) return { error: 'NotFound' };
  const run = await io.fetch('PayRun', runId);
  if (!run) return { error: 'NotFound' };
  const raw = await io.get('recon:' + runId);
  if (!raw) return { result: { state: 'pending', lines: 0, mismatched: 0 } };
  const parts = String(raw).split(':');
  return {
    result: {
      state: parts[0] || 'pending',
      lines: Number(parts[1] || 0),
      mismatched: Number(parts[2] || 0),
    },
  };
}
