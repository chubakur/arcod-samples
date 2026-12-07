export async function listSources(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const page = await io.find('Source', { where: { ownerId: actor.id }, order: 'createdAt desc', limit: 100 });
  return { result: page.items };
}
