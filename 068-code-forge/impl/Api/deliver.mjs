// The merge event to the CI provider. A non-200 is thrown, not swallowed, so
// the queue retries; the provider is idempotent by pull id.
export async function deliver(input, io) {
  const prId = String(input.prId || '');
  const repoId = String(input.repoId || '');
  const event = String(input.event || 'pull_request.merged');
  const answer = await io.remote('CiHook', 'notify', { event, prId, repoId });
  if (!answer || Number(answer.status) !== 200) {
    throw new Error('ci hook answered ' + (answer ? answer.status : 0));
  }
  return { result: { delivered: true, prId } };
}
