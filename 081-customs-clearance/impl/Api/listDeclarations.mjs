export async function listDeclarations(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const found = await io.find('Declaration', { where: { brokerId: actor.id }, limit: 100 });
  return { result: (found && found.items) || [] };
}
