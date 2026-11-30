// Publishing freezes every approved row into the next numbered bundle. The
// row is only a claim: the buildBundle consumer writes the bytes and the mail.
export async function publish(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  if (!projectId) return { error: 'NotFound' };

  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (project.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const approved = await io.count('Translation', { where: { projectId, status: 'approved' } });
  if (!approved) return { error: 'Conflict' };

  const existing = await io.count('Bundle', { where: { projectId } });
  const version = Number(existing) + 1;
  const bundle = {
    id: await io.new(),
    projectId,
    version,
    s3Key: '',
    createdAt: new Date().toISOString(),
    publishedAt: null,
  };
  bundle.status = 'queued';
  await io.insert('Bundle', bundle);
  await io.queuePublish('bundles', { bundleId: bundle.id });
  return { result: bundle };
}
