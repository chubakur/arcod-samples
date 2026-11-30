// Owned projects plus the projects joined as a translator. A translator sees
// only the projects they joined, never the whole catalogue.
export async function myProjects(input, io) {
  const actor = await io.actor();
  const owned = await io.find('Project', { where: { ownerId: actor.id }, limit: 100 });
  const memberships = await io.find('Member', { where: { userId: actor.id }, limit: 100 });
  const seen = {};
  const rows = [];
  for (const project of owned.items || []) {
    if (seen[project.id]) continue;
    seen[project.id] = true;
    rows.push(project);
  }
  for (const member of memberships.items || []) {
    if (seen[member.projectId]) continue;
    const project = await io.fetch('Project', member.projectId);
    if (!project) continue;
    seen[project.id] = true;
    rows.push(project);
  }
  return { result: rows };
}
