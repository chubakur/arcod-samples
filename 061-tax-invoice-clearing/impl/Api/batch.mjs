export async function batch(input, io) {
  const actor = await io.actor();
  const batchId = String(input.batchId || '').trim();
  if (!batchId) return { error: 'NotFound' };
  const row = await io.fetch('Batch', batchId);
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  return { result: row };
}
