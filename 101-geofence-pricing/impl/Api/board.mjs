export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const zones = await io.count('Zone', { where: {} });
  const activeZones = await io.count('Zone', { where: { active: true } });
  const orders = await io.count('Order', { where: {} });
  const priced = await io.count('Order', { where: { state: 'priced' } });
  const rejected = await io.count('Order', { where: { state: 'rejected' } });
  const invoices = await io.count('Invoice', { where: {} });
  const distanceKm = await io.aggregate('Invoice', { field: 'distanceKm', op: 'sum', where: {} });
  const revenueCents = await io.aggregate('Invoice', { field: 'totalCents', op: 'sum', where: {} });
  const taxCents = await io.aggregate('Invoice', { field: 'taxCents', op: 'sum', where: {} });
  const allMetrics = await io.olapSelect('OrderMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const pricedMetrics = await io.olapSelect('OrderMetric', {
    where: { state: 'priced' },
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  return {
    result: {
      zones: Number(zones || 0),
      activeZones: Number(activeZones || 0),
      orders: Number(orders || 0),
      priced: Number(priced || 0),
      rejected: Number(rejected || 0),
      invoices: Number(invoices || 0),
      distanceKm: Number(distanceKm || 0),
      revenueCents: Number(revenueCents || 0),
      taxCents: Number(taxCents || 0),
      metrics: Number(((allMetrics || [])[0] || {}).n || 0),
      pricedMetrics: Number(((pricedMetrics || [])[0] || {}).n || 0),
    },
  };
}