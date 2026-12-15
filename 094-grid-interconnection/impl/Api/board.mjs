export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('engineer') && !roles.includes('regulator')) return { error: 'Forbidden' };
  const feeders = await io.count('Feeder', { where: {} });
  const applications = await io.count('Application', { where: {} });
  const studies = await io.count('Study', { where: {} });
  const approved = await io.count('Application', { where: { state: 'approved' } });
  const rejected = await io.count('Application', { where: { state: 'rejected' } });
  const studying = await io.count('Application', { where: { state: 'studying' } });
  const totalMw = await io.aggregate('Application', {
    field: 'capacityMw',
    op: 'sum',
    where: { state: 'approved' },
  });
  const totalAllocated = await io.aggregate('Application', {
    field: 'allocatedCostCents',
    op: 'sum',
    where: {},
  });
  const metricRows = await io.olapSelect('GridMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  return {
    result: {
      feeders: Number(feeders || 0),
      applications: Number(applications || 0),
      studies: Number(studies || 0),
      approved: Number(approved || 0),
      rejected: Number(rejected || 0),
      studying: Number(studying || 0),
      totalMw: Number(totalMw || 0),
      totalAllocatedCents: Number(totalAllocated || 0),
      metrics: Number(((metricRows || [])[0] || {}).n || 0),
    },
  };
}
