export async function getScreen(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const declaration = await io.fetch('Declaration', String(input.declarationId || ''));
  if (!declaration) return { error: 'NotFound' };
  if (declaration.brokerId !== actor.id) return { error: 'Forbidden' };
  const found = await io.find('ScreenResult', {
    where: { declarationId: declaration.id },
    order: 'createdAt desc',
    limit: 1,
  });
  const row = ((found && found.items) || [])[0];
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
