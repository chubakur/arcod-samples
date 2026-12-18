export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const routes = await io.count('Route', { where: {} });
  const activeRoutes = await io.count('Route', { where: { active: true } });
  const wagons = await io.count('Wagon', { where: {} });
  const activeWagons = await io.count('Wagon', { where: { active: true } });
  const requests = await io.count('FreightRequest', { where: {} });
  const invoiced = await io.count('FreightRequest', { where: { state: 'invoiced' } });
  const rejected = await io.count('FreightRequest', { where: { state: 'rejected' } });
  const invoices = await io.count('Invoice', { where: {} });
  const freightCents = await io.aggregate('Invoice', { field: 'freightCents', op: 'sum', where: {} });
  const surchargeCents = await io.aggregate('Invoice', { field: 'surchargeCents', op: 'sum', where: {} });
  const vatCents = await io.aggregate('Invoice', { field: 'vatCents', op: 'sum', where: {} });
  const totalCents = await io.aggregate('Invoice', { field: 'totalCents', op: 'sum', where: {} });
  const allMetrics = await io.olapSelect('ShipmentMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const invoicedMetrics = await io.olapSelect('ShipmentMetric', {
    where: { state: 'invoiced' },
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  return {
    result: {
      routes: Number(routes || 0),
      activeRoutes: Number(activeRoutes || 0),
      wagons: Number(wagons || 0),
      activeWagons: Number(activeWagons || 0),
      requests: Number(requests || 0),
      invoiced: Number(invoiced || 0),
      rejected: Number(rejected || 0),
      invoices: Number(invoices || 0),
      freightCents: Number(freightCents || 0),
      surchargeCents: Number(surchargeCents || 0),
      vatCents: Number(vatCents || 0),
      totalCents: Number(totalCents || 0),
      metrics: Number(((allMetrics || [])[0] || {}).n || 0),
      invoicedMetrics: Number(((invoicedMetrics || [])[0] || {}).n || 0),
    },
  };
}
