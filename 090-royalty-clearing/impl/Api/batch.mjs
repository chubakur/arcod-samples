export async function batch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('distributor') && !roles.includes('accountant')) return { error: 'Forbidden' };

  const batchId = String(input.batchId || '');
  const row = await io.fetch('Batch', batchId);
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: String(row.id),
      period: String(row.period),
      clientBatchId: String(row.clientBatchId),
      lineCount: Number(row.lineCount || 0),
      included: Number(row.included || 0),
      unmatched: Number(row.unmatched || 0),
      rejected: Number(row.rejected || 0),
      grossCents: Number(row.grossCents || 0),
      state: String(row.state),
      createdAt: String(row.createdAt),
    },
  };
}
