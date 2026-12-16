export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const sites = await io.count('Site', { where: {} });
  const shipments = await io.count('Shipment', { where: {} });
  const batches = await io.count('Batch', { where: {} });
  const excursions = await io.count('Excursion', { where: {} });
  const dispositions = await io.count('Disposition', { where: {} });
  const lost = await io.aggregate('Excursion', { field: 'lostUnits', op: 'sum', where: {} });
  const critical = await io.count('Excursion', { where: { severity: 'critical' } });
  const major = await io.count('Excursion', { where: { severity: 'major' } });
  const minor = await io.count('Excursion', { where: { severity: 'minor' } });
  const metricRows = await io.olapSelect('ColdMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const metrics = Number(((metricRows || [])[0] || {}).n || 0);
  return {
    result: {
      sites: Number(sites || 0),
      shipments: Number(shipments || 0),
      batches: Number(batches || 0),
      excursions: Number(excursions || 0),
      dispositions: Number(dispositions || 0),
      lostUnits: Number(lost || 0),
      critical: Number(critical || 0),
      major: Number(major || 0),
      minor: Number(minor || 0),
      metrics,
    },
  };
}
