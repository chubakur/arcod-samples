export async function listRotations(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const found = await io.find('Rotation', { order: '-createdAt', limit: 100 });
  return { result: (found && found.items) || [] };
}
