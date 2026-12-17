export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const airlines = await io.count('Airline', { where: {} });
  const airports = await io.count('Airport', { where: {} });
  const seasons = await io.count('Season', { where: {} });
  const requests = await io.count('SlotRequest', { where: {} });
  const allocations = await io.count('Allocation', { where: {} });
  const allocated = await io.count('Allocation', { where: { allocationStatus: 'allocated' } });
  const partial = await io.count('Allocation', { where: { allocationStatus: 'partial' } });
  const waitlisted = await io.count('Allocation', { where: { allocationStatus: 'waitlisted' } });
  const rejected = await io.count('Allocation', { where: { allocationStatus: 'rejected' } });
  const grantedSlots = await io.aggregate('Allocation', { field: 'grantedSlots', op: 'sum', where: {} });
  const chargeCents = await io.aggregate('Allocation', { field: 'chargeCents', op: 'sum', where: {} });
  const metricRows = await io.olapSelect('SlotMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const metrics = Number(((metricRows || [])[0] || {}).n || 0);
  return {
    result: {
      airlines: Number(airlines || 0),
      airports: Number(airports || 0),
      seasons: Number(seasons || 0),
      requests: Number(requests || 0),
      allocations: Number(allocations || 0),
      allocated: Number(allocated || 0),
      partial: Number(partial || 0),
      waitlisted: Number(waitlisted || 0),
      rejected: Number(rejected || 0),
      grantedSlots: Number(grantedSlots || 0),
      chargeCents: Number(chargeCents || 0),
      metrics,
    },
  };
}
