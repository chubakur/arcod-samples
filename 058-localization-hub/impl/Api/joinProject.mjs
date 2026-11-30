// A translator joins with the project id. The membership row is unique per
// (projectId, userId), so a second join answers 200 with the same row.
export async function joinProject(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  if (!projectId) return { error: 'NotFound' };

  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };

  const found = await io.find('Member', {
    where: { projectId, userId: actor.id },
    limit: 1,
  });
  const existing = (found.items || [])[0];
  if (existing) return { result: existing, status: 'existed' };

  const member = {
    id: await io.new(),
    projectId,
    userId: actor.id,
    role: 'translator',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Member', member);
  return { result: member };
}
