// The owner can send a submission back with a reason. The reason is appended to
// the quality issues, so the translator sees both rule failures and the human
// comment in one list.
export async function reject(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  const msgKey = String(input.msgKey || '');
  const reason = String(input.reason || '').trim();
  if (!projectId || !msgKey) return { error: 'NotFound' };
  if (!reason || reason.length > 300) return { error: 'Invalid' };

  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (project.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const found = await io.find('Translation', {
    where: { projectId, msgKey },
    limit: 1,
  });
  const row = (found.items || [])[0];
  if (!row) return { error: 'NotFound' };
  if (row.status === 'approved' || row.status === 'rejected') return { error: 'Conflict' };

  const issues = Array.isArray(row.issues) ? row.issues.slice() : [];
  issues.push('rejected: ' + reason);
  const status = 'rejected';
  await io.update('Translation', row.id, {
    status,
    issues,
    updatedAt: new Date().toISOString(),
  });
  return { result: Object.assign({}, row, { status, issues }) };
}
