// A pull request freezes two commit heads and hands their manifest keys to the
// Go diff engine. The row is born "diffing": no verdict exists yet, and the
// answer says so with 202.
export async function openPull(input, io) {
  const actor = await io.actor();
  const repoId = String(input.repoId || '');
  const title = String(input.title || '').trim();
  const sourceBranch = String(input.sourceBranch || '').trim();
  const targetBranch = String(input.targetBranch || '').trim();

  if (!title || title.length > 120) return { error: 'Invalid' };
  if (!sourceBranch || !targetBranch) return { error: 'Invalid' };
  if (sourceBranch === targetBranch) return { error: 'Conflict' };

  const repo = await io.fetch('Repo', repoId);
  if (!repo) return { error: 'NotFound' };
  if (repo.ownerId !== actor.id) return { error: 'Forbidden' };

  const head = await io.find('Commit', { where: { repoId, branch: sourceBranch }, order: 'createdAt desc', limit: 1 });
  const base = await io.find('Commit', { where: { repoId, branch: targetBranch }, order: 'createdAt desc', limit: 1 });
  const headCommit = (head.items || [])[0];
  const baseCommit = (base.items || [])[0];
  if (!headCommit || !baseCommit) return { error: 'Invalid' };

  const number = (await io.count('PullRequest', { where: { repoId } })) + 1;
  const now = new Date().toISOString();
  const pull = {
    id: await io.new(),
    repoId,
    number,
    title,
    sourceBranch,
    targetBranch,
    baseCommitId: baseCommit.id,
    headCommitId: headCommit.id,
    author: actor.name || actor.id,
    authorEmail: repo.ownerEmail,
    phase: 'diffing',
    verdict: '',
    riskScore: 0,
    notes: '',
    additions: 0,
    deletions: 0,
    filesChanged: 0,
    patchKey: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('PullRequest', pull);

  await io.queuePublish('pr_diff', {
    prId: pull.id,
    repoId,
    title,
    author: pull.author,
    baseCommitId: baseCommit.id,
    headCommitId: headCommit.id,
    baseManifestKey: 'commits/' + repoId + '/' + baseCommit.id + '/manifest.json',
    headManifestKey: 'commits/' + repoId + '/' + headCommit.id + '/manifest.json',
  });
  return { result: pull };
}
