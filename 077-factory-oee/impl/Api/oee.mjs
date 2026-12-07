export async function oee(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const period = String(input.period || '').trim();
  if (!/^\d{4}-\d{2}$/.test(period)) return { error: 'Invalid' };
  const rows = await io.olapSelect('OeeEvent', {
    where: { period },
    metrics: [
      { name: 'runs', op: 'count', field: 'runId', distinct: true },
      { name: 'goodQty', op: 'sum', field: 'goodQty' },
      { name: 'scrapQty', op: 'sum', field: 'scrapQty' },
      { name: 'avgOeeBps', op: 'avg', field: 'oeeBps' },
    ],
  });
  const row = (rows || [])[0] || {};
  return {
    result: {
      period,
      runs: Number(row.runs || 0),
      goodQty: Number(row.goodQty || 0),
      scrapQty: Number(row.scrapQty || 0),
      avgOeeBps: Math.round(Number(row.avgOeeBps || 0)),
    },
  };
}
