// Approval is the owner's quality gate. Only an auto_ok row can pass; a
// needs_review row must be resubmitted after the issues are fixed.
export async function approve(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  const msgKey = String(input.msgKey || '');
  if (!projectId || !msgKey) return { error: 'NotFound' };

  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (project.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const found = await io.find('Translation', {
    where: { projectId, msgKey },
    limit: 1,
  });
  const row = (found.items || [])[0];
  if (!row) return { error: 'NotFound' };
  if (row.status !== 'auto_ok') return { error: 'Conflict' };

  const status = 'approved';
  await io.update('Translation', row.id, {
    status,
    updatedAt: new Date().toISOString(),
  });
  return { result: Object.assign({}, row, { status }) };
}
