export async function rotation(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Rotation', String(input.rotationId || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
