// Only a reviewed pull may merge, and only the repository owner may merge it.
// The target branch moves to the reviewed head (fast-forward); the CI event
// leaves on the queue, so a slow provider never blocks the answer.
export async function mergePull(input, io) {
  const actor = await io.actor();
  const pullId = String(input.pullId || '');
  const pull = await io.fetch('PullRequest', pullId);
  if (!pull) return { error: 'NotFound' };

  const repo = await io.fetch('Repo', pull.repoId);
  if (!repo || repo.ownerId !== actor.id) return { error: 'Forbidden' };
  if (pull.phase === 'merged' || pull.phase !== 'reviewed') return { error: 'Conflict' };

  const found = await io.find('Branch', { where: { repoId: pull.repoId, name: pull.targetBranch }, limit: 1 });
  const target = (found.items || [])[0];
  if (!target) return { error: 'Conflict' };

  const now = new Date().toISOString();
  await io.update('Branch', target.id, { headCommitId: pull.headCommitId, updatedAt: now });
  await io.update('PullRequest', pullId, { phase: 'merged', updatedAt: now });
  await io.queuePublish('pr_merged', {
    prId: pullId,
    repoId: pull.repoId,
    event: 'pull_request.merged',
  });

  const row = await io.fetch('PullRequest', pullId);
  return { result: row };
}
