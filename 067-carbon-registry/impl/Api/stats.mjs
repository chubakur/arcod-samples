export async function stats(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  const project = await io.remote('LedgerApi', 'project', { projectId });
  if (project.status === 404 || !project.body) return { error: 'NotFound' };
  if (project.body.ownerId !== actor.id) return { error: 'Forbidden' };
  const answer = await io.remote('LedgerApi', 'stats', { projectId });
  if (answer.status !== 200 || !answer.body) throw new Error('ledger answered ' + answer.status);
  return { result: answer.body };
}
