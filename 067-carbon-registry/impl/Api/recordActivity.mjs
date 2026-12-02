// The only writer of the ClickHouse table. A retried message appends the same
// row twice; the endpoint reads it as a sum, so a duplicate is visible rather
// than silently merged.
export async function recordActivity(input, io) {
  const projectId = String(input.projectId || '');
  const batchId = String(input.batchId || '');
  const kind = String(input.kind || '');
  if (!projectId || !batchId || (kind !== 'transfer' && kind !== 'retire')) {
    return { result: { skipped: true } };
  }
  await io.olapAppend('Activity', {
    id: await io.new(),
    kind,
    projectId,
    batchId,
    quantity: Number(input.quantity || 0),
    holder: String(input.holder || ''),
    at: String(input.at || new Date().toISOString()),
  });
  return { result: { archived: true } };
}
