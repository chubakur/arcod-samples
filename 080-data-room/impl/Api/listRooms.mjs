export async function listRooms(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const page = await io.find('Room', { where: { ownerId: actor.id }, order: 'createdAt desc', limit: 100 });
  return { result: page.items || [] };
}
