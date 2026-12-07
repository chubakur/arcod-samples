export async function inspection(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const inspectionId = String(input.inspectionId || '');
  if (!inspectionId) return { error: 'Invalid' };
  const row = await io.fetch('Inspection', inspectionId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
