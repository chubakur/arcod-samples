// Incidents come from the ledger, alert volume from ClickHouse. The two are
// joined here, in the door, because neither store may read the other.
export async function stats(input, io) {
  const serviceId = String(input.serviceId || '').trim();
  if (!serviceId) return { error: 'Invalid' };
  const service = await io.remote('LedgerApi', 'service', { serviceId });
  if (service.status === 404 || !service.body) return { error: 'NotFound' };

  const counters = await io.remote('LedgerApi', 'serviceStats', { serviceId });
  if (counters.status !== 200 || !counters.body) throw new Error('ledger answered ' + counters.status);

  const rows = await io.olapSelect('AlertEvent', {
    where: { serviceId },
    groupBy: ['rule'],
    metrics: [
      { name: 'alerts', op: 'count', field: 'id', distinct: true },
      { name: 'lastTs', op: 'max', field: 'ts' },
    ],
    // order names columns, not aliases: the rule order is applied below.
    limit: 20,
  });
  const byRule = (Array.isArray(rows) ? rows : []).map((row) => ({
    rule: String(row.rule || ''),
    alerts: Number(row.alerts || 0),
  }));
  byRule.sort((a, b) => b.alerts - a.alerts);
  const alerts = byRule.reduce((sum, row) => sum + row.alerts, 0);
  return {
    result: {
      serviceId,
      opened: Number(counters.body.opened || 0),
      alerts,
      resolved: Number(counters.body.resolved || 0),
      mttrSeconds: Number(counters.body.mttrSeconds || 0),
      byRule,
    },
  };
}
