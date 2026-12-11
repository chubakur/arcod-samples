// SQL counts for the state, ClickHouse for the moves, and the SQL invoice sum
// for the money. A terminal with no moves is zero, not a 404.
export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('operator')) return { error: 'Forbidden' };

  const containers = await io.count('Container', { where: {} });
  const inYard = await io.count('Container', { where: { state: 'yard' } });
  const cleared = await io.count('Container', { where: { customs: 'released' } });
  const moves = await io.olapSelect('YardMove', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const page = await io.find('Invoice', { where: {} });
  const invoices = Array.isArray(page) ? page : ((page && page.items) || []);
  let billedCents = 0;
  for (const row of invoices) billedCents += Number(row.totalCents || 0);
  return {
    result: {
      containers,
      inYard,
      cleared,
      moves: Number(((moves || [])[0] || {}).n || 0),
      billedCents,
    },
  };
}
