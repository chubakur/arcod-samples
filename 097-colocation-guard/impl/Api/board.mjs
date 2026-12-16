export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const customers = await io.count('Customer', { where: {} });
  const halls = await io.count('Hall', { where: {} });
  const contracts = await io.count('Contract', { where: {} });
  const batches = await io.count('Batch', { where: {} });
  const assessments = await io.count('Assessment', { where: {} });
  const invoices = await io.count('Invoice', { where: {} });
  const overageWh = await io.aggregate('Assessment', { field: 'overageWh', op: 'sum', where: {} });
  const chargeCents = await io.aggregate('Assessment', { field: 'chargeCents', op: 'sum', where: {} });
  const critical = await io.count('Assessment', { where: { severity: 'critical' } });
  const major = await io.count('Assessment', { where: { severity: 'major' } });
  const minor = await io.count('Assessment', { where: { severity: 'minor' } });
  const metricRows = await io.olapSelect('PowerMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const metrics = Number(((metricRows || [])[0] || {}).n || 0);
  return {
    result: {
      customers: Number(customers || 0),
      halls: Number(halls || 0),
      contracts: Number(contracts || 0),
      batches: Number(batches || 0),
      assessments: Number(assessments || 0),
      invoices: Number(invoices || 0),
      overageWh: Number(overageWh || 0),
      chargeCents: Number(chargeCents || 0),
      critical: Number(critical || 0),
      major: Number(major || 0),
      minor: Number(minor || 0),
      metrics,
    },
  };
}
