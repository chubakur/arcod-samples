export async function stats(input, io) {
  const actor = await io.actor();
  const repoId = String(input.repoId || '');
  const repo = await io.fetch('Repo', repoId);
  if (!repo) return { error: 'NotFound' };
  if (repo.ownerId !== actor.id) return { error: 'Forbidden' };

  const commits = await io.count('Commit', { where: { repoId } });
  const total = await io.count('PullRequest', { where: { repoId } });
  const merged = await io.count('PullRequest', { where: { repoId, phase: 'merged' } });
  const blocked = await io.count('PullRequest', { where: { repoId, phase: 'blocked' } });
  const additions = await io.aggregate('PullRequest', { field: 'additions', op: 'sum', where: { repoId } });

  return {
    result: {
      repoId,
      commits,
      pulls: total,
      open: total - merged - blocked,
      merged,
      blocked,
      additions: Number(additions || 0),
    },
  };
}
