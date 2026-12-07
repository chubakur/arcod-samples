export async function analyticsSummary(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const period = String(input.period || '').trim();
  if (!/^\d{4}-\d{2}$/.test(period)) return { error: 'Invalid' };
  const rows = await io.olapSelect('TransferEvent', {
    metrics: [
      { name: 'count', op: 'count', field: 'id', distinct: true },
      { name: 'volumeMinor', op: 'sum', field: 'amountMinor' },
    ],
  });
  const row = (rows || [])[0] || {};
  return {
    result: {
      period,
      count: Number(row.count || 0),
      volumeMinor: Number(row.volumeMinor || 0),
    },
  };
}
