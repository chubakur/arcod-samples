export async function violations(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const rotationId = String(input.rotationId || '');
  const row = await io.fetch('Rotation', rotationId);
  if (!row) return { error: 'NotFound' };
  const found = await io.find('LegalityCheck', { where: { rotationId }, limit: 100 });
  return { result: (found && found.items) || [] };
}
