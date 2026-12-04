export async function batch(input, io) {
  const batchId = String(input.batchId || '');
  const row = await io.fetch('EventBatch', batchId);
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: row.id,
      phase: row.phase,
      received: Number(row.received || 0),
      accepted: Number(row.accepted || 0),
      rejected: Number(row.rejected || 0),
      duplicates: Number(row.duplicates || 0),
      cleanKey: String(row.cleanKey || ''),
    },
  };
}
