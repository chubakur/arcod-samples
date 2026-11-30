// The typed OLAP read. ClickHouse answers 64-bit integers as strings in FORMAT
// JSON, so every quantity goes through Number before it reaches the shape.
// A DateTime64 query parameter is parsed strictly: ISO with T/Z is rejected,
// so a datetime becomes ClickHouse's own spelling (arcod issue).
const chTimeSummary = (value) => new Date(value).toISOString().replace('T', ' ').replace('Z', '');

export async function usageSummary(input, io) {
  const accountId = String(input.accountId || '');
  const account = accountId ? await io.fetch('Account', accountId) : null;
  if (!account) return { error: 'NotFound' };

  const from = input.from ? new Date(String(input.from)) : new Date('1970-01-01T00:00:00.000Z');
  const to = input.to ? new Date(String(input.to)) : new Date('2100-01-01T00:00:00.000Z');
  if (Number.isNaN(from.getTime()) || Number.isNaN(to.getTime())) return { error: 'NotFound' };

  const rows = await io.olapSelect('UsageEvent', {
    where: { accountId, at: { gte: chTimeSummary(from), lt: chTimeSummary(to) } },
    groupBy: ['metric'],
    metrics: [{ name: 'quantity', op: 'sum', field: 'quantity' }],
    order: 'metric asc',
    limit: 10,
  });

  const totals = rows.map((row) => ({
    metric: String(row.metric),
    quantity: Number(row.quantity || 0),
  }));
  return { result: { accountId, from: from.toISOString(), to: to.toISOString(), totals } };
}
