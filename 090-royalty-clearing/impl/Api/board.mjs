// SQL owns the statements, ClickHouse owns the closed-period metrics: the
// accountant sees money and the analytical row count in one answer.
export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('accountant')) return { error: 'Forbidden' };

  const works = await io.count('Work', { where: {} });
  const batches = await io.count('Batch', { where: {} });
  const statements = await io.count('Statement', { where: {} });
  const totalCents = await io.aggregate('Statement', {
    field: 'amountCents',
    op: 'sum',
    where: {},
  });
  const plays = await io.aggregate('Statement', {
    field: 'plays',
    op: 'sum',
    where: {},
  });
  const metrics = await io.olapSelect('RoyaltyMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  return {
    result: {
      works,
      batches,
      statements,
      totalCents: Number(totalCents || 0),
      metrics: Number(((metrics || [])[0] || {}).n || 0),
      plays: Number(plays || 0),
    },
  };
}
