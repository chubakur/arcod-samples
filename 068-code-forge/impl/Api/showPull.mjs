export async function showPull(input, io) {
  const pullId = String(input.pullId || '');
  const row = await io.fetch('PullRequest', pullId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
