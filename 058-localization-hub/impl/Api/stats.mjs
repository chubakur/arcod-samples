// Catalogue counters and the total word volume. count and aggregate keep the
// stats a database question, not a full scan of every row.
export async function stats(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  if (!projectId) return { error: 'NotFound' };
  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (!(await l10nCanView(io, actor, project))) return { error: 'Forbidden' };

  const total = await io.count('Translation', { where: { projectId } });
  const approved = await io.count('Translation', { where: { projectId, status: 'approved' } });
  const needsReview = await io.count('Translation', { where: { projectId, status: 'needs_review' } });
  const pending = await io.count('Translation', { where: { projectId, status: 'new' } });
  const words = await io.aggregate('Translation', { field: 'words', op: 'sum', where: { projectId } });
  const bundles = await io.count('Bundle', { where: { projectId, status: 'published' } });
  return {
    result: {
      total,
      approved,
      needsReview,
      pending,
      words: words || 0,
      bundles,
    },
  };
}

async function l10nCanView(io, actor, project) {
  if (actor.admin) return true;
  if (project.ownerId === actor.id) return true;
  const found = await io.find('Member', {
    where: { projectId: project.id, userId: actor.id },
    limit: 1,
  });
  return (found.items || []).length > 0;
}
