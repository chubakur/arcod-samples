export async function getDeclaration(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const declaration = await io.fetch('Declaration', String(input.declarationId || ''));
  if (!declaration) return { error: 'NotFound' };
  if (declaration.brokerId !== actor.id) return { error: 'Forbidden' };
  return { result: declaration };
}
