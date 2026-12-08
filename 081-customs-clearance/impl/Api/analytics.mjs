// ClickHouse answers 64-bit integers as strings, so every metric goes through
// Number before it reaches the typed shape.
export async function analytics(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const rows = await io.olapSelect('DutyEvent', {
    groupBy: ['chapter'],
    metrics: [
      { name: 'entries', op: 'count', field: 'id' },
      { name: 'dutyCents', op: 'sum', field: 'dutyCents' },
      { name: 'vatCents', op: 'sum', field: 'vatCents' },
    ],
    order: 'chapter asc',
    limit: 100,
  });
  return {
    result: rows.map((row) => ({
      chapter: String(row.chapter),
      entries: Number(row.entries || 0),
      dutyCents: Number(row.dutyCents || 0),
      vatCents: Number(row.vatCents || 0),
    })),
  };
}
