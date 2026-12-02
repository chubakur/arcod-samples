// ClickHouse answers 64-bit integers as strings, so the count goes through
// Number before it reaches the typed row.
export async function stats(input, io) {
  const rows = await io.olapSelect('CacheEvent', {
    groupBy: ['outcome'],
    metrics: [{ name: 'events', op: 'count', field: 'id' }],
    order: 'outcome asc',
    limit: 20,
  });
  return {
    result: rows.map((row) => ({
      outcome: String(row.outcome),
      events: Number(row.events) || 0,
    })),
  };
}
