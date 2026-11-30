// The catalogue of imported strings with their translation state.
export async function messages(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  if (!projectId) return { error: 'NotFound' };
  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (!(await l10nCanRead(io, actor, project))) return { error: 'Forbidden' };
  const rows = await io.find('Translation', { where: { projectId }, limit: 1000 });
  return { result: rows.items || [] };
}

async function l10nCanRead(io, actor, project) {
  if (actor.admin) return true;
  if (project.ownerId === actor.id) return true;
  const found = await io.find('Member', {
    where: { projectId: project.id, userId: actor.id },
    limit: 1,
  });
  return (found.items || []).length > 0;
}
