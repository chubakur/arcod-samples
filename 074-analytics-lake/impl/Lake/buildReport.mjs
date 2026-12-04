// The one aggregation in the system: totals by tenant for the period and a
// breakdown by event name, both typed selects. The CSV is a lake artifact;
// the row points at it and the tenant gets one letter.
export async function buildReport(input, io) {
  const reportId = String(input.reportId || '');
  const tenantId = String(input.tenantId || '');
  const fromAt = String(input.fromAt || '');
  const toAt = String(input.toAt || '');
  if (!reportId || !tenantId) return { result: { built: false } };

  const row = await io.fetch('Report', reportId);
  if (!row) return { result: { built: false } };

  const totals = await io.olapSelect('Event', {
    where: { tenantId, occurredAt: { gte: fromAt, lt: toAt } },
    groupBy: ['tenantId'],
    metrics: [
      { name: 'events', op: 'count' },
      { name: 'actors', op: 'count', field: 'actorId', distinct: true },
      { name: 'bots', op: 'sum', field: 'isBot' },
    ],
    limit: 1,
  });
  const byName = await io.olapSelect('Event', {
    where: { tenantId, occurredAt: { gte: fromAt, lt: toAt } },
    groupBy: ['name'],
    metrics: [
      { name: 'events', op: 'count' },
      { name: 'actors', op: 'count', field: 'actorId', distinct: true },
      { name: 'bots', op: 'sum', field: 'isBot' },
    ],
    order: 'name asc',
    limit: 100,
  });

  const total = totals[0] || {};
  const events = Number(total.events || 0);
  const actors = Number(total.actors || 0);
  const bots = Number(total.bots || 0);
  const csv = ['event,events,actors,bots']
    .concat(byName.map((entry) => [
      '"' + String(entry.name || '').replace(/"/g, '""') + '"',
      Number(entry.events || 0),
      Number(entry.actors || 0),
      Number(entry.bots || 0),
    ].join(',')))
    .join(String.fromCharCode(10)) + String.fromCharCode(10);

  const reportKey = 'reports/' + reportId + '.csv';
  await io.blobPut(reportKey, csv, 'text/csv');
  const completedAt = new Date().toISOString();
  await io.update('Report', reportId, {
    phase: 'done',
    events,
    actors,
    bots,
    reportKey,
    completedAt,
  });

  const tenant = await io.fetch('Tenant', tenantId);
  if (tenant && tenant.contactEmail) {
    await io.mailSend({
      from: 'lake@analytics.test',
      to: String(tenant.contactEmail),
      subject: 'Report ready: ' + tenant.name,
      text: 'Report ' + reportId + ' is ready.' + String.fromCharCode(10)
        + 'Events: ' + events + ', actors: ' + actors + ', bots: ' + bots + String.fromCharCode(10)
        + 'CSV: ' + reportKey + String.fromCharCode(10),
    });
  }
  return { result: { built: true, events, actors, bots } };
}
