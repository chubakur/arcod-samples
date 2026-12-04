// Two typed selects, no raw SQL: totals over the tenant (distinct actors at
// the database, not a JS Set) and the breakdown by event name.
export async function overview(input, io) {
  const tenantId = String(input.tenantId || '');
  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant) return { error: 'NotFound' };

  const totals = await io.olapSelect('Event', {
    where: { tenantId },
    groupBy: ['tenantId'],
    metrics: [
      { name: 'events', op: 'count' },
      { name: 'actors', op: 'count', field: 'actorId', distinct: true },
      { name: 'bots', op: 'sum', field: 'isBot' },
    ],
    limit: 1,
  });
  const rows = await io.olapSelect('Event', {
    where: { tenantId },
    groupBy: ['name'],
    metrics: [
      { name: 'events', op: 'count' },
      { name: 'actors', op: 'count', field: 'actorId', distinct: true },
      { name: 'bots', op: 'sum', field: 'isBot' },
    ],
    order: 'name asc',
    limit: 50,
  });

  const total = totals[0] || {};
  return {
    result: {
      tenantId,
      events: Number(total.events || 0),
      actors: Number(total.actors || 0),
      bots: Number(total.bots || 0),
      top: rows.map((row) => ({
        name: String(row.name || ''),
        events: Number(row.events || 0),
        actors: Number(row.actors || 0),
        bots: Number(row.bots || 0),
      })),
    },
  };
}
