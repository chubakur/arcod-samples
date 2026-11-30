// Import history for the owner and joined translators.
export async function imports(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  if (!projectId) return { error: 'NotFound' };
  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (!(await l10nCanList(io, actor, project))) return { error: 'Forbidden' };
  const rows = await io.find('ImportJob', { where: { projectId }, limit: 100 });
  return { result: rows.items || [] };
}

async function l10nCanList(io, actor, project) {
  if (actor.admin) return true;
  if (project.ownerId === actor.id) return true;
  const found = await io.find('Member', {
    where: { projectId: project.id, userId: actor.id },
    limit: 1,
  });
  return (found.items || []).length > 0;
}
