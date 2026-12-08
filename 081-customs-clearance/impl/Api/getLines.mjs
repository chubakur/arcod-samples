export async function getLines(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const declaration = await io.fetch('Declaration', String(input.declarationId || ''));
  if (!declaration) return { error: 'NotFound' };
  if (declaration.brokerId !== actor.id) return { error: 'Forbidden' };
  const found = await io.find('DeclarationLine', {
    where: { declarationId: declaration.id },
    order: 'sku asc',
    limit: 200,
  });
  return { result: (found && found.items) || [] };
}
