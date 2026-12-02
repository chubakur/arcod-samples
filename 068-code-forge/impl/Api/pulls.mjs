export async function pulls(input, io) {
  const actor = await io.actor();
  const repoId = String(input.repoId || '');
  const repo = await io.fetch('Repo', repoId);
  if (!repo) return { error: 'NotFound' };
  if (repo.ownerId !== actor.id) return { error: 'Forbidden' };
  const page = await io.find('PullRequest', { where: { repoId }, order: 'number desc', limit: 20 });
  return { result: page.items || [] };
}
