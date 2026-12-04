// The stored row is the durable answer; the rows are read again from
// ClickHouse so a finished report and a live query cannot disagree.
export async function report(input, io) {
  const reportId = String(input.reportId || '');
  const row = await io.fetch('Report', reportId);
  if (!row) return { error: 'NotFound' };
  if (row.phase !== 'done') return { result: { report: row, rows: [] } };

  const rows = await io.olapSelect('Event', {
    where: { tenantId: row.tenantId, occurredAt: { gte: row.fromAt, lt: row.toAt } },
    groupBy: ['name'],
    metrics: [
      { name: 'events', op: 'count' },
      { name: 'actors', op: 'count', field: 'actorId', distinct: true },
      { name: 'bots', op: 'sum', field: 'isBot' },
    ],
    order: 'name asc',
    limit: 100,
  });
  return {
    result: {
      report: row,
      rows: rows.map((entry) => ({
        name: String(entry.name || ''),
        events: Number(entry.events || 0),
        actors: Number(entry.actors || 0),
        bots: Number(entry.bots || 0),
      })),
    },
  };
}
