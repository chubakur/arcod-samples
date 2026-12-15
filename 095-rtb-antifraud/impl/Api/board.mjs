export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const advertisers = await io.count('Advertiser', { where: {} });
  const campaigns = await io.count('Campaign', { where: {} });
  const events = await io.count('Event', { where: {} });
  const validEvents = await io.count('Event', { where: { state: 'valid' } });
  const fraudEvents = await io.count('Event', { where: { state: 'fraud' } });
  const acts = await io.count('Act', { where: {} });
  const settledCents = await io.aggregate('Charge', { field: 'amountCents', op: 'sum', where: { state: 'settled' } });
  const reservedCents = await io.aggregate('Charge', { field: 'amountCents', op: 'sum', where: { state: 'reserved' } });
  const declinedCents = await io.aggregate('Charge', { field: 'amountCents', op: 'sum', where: { state: 'declined' } });
  const metricRows = await io.olapSelect('AdMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const metrics = Number(((metricRows || [])[0] || {}).n || 0);
  return {
    result: {
      advertisers: Number(advertisers || 0),
      campaigns: Number(campaigns || 0),
      events: Number(events || 0),
      validEvents: Number(validEvents || 0),
      fraudEvents: Number(fraudEvents || 0),
      settledCents: Number(settledCents || 0),
      reservedCents: Number(reservedCents || 0),
      declinedCents: Number(declinedCents || 0),
      metrics,
      acts: Number(acts || 0),
    },
  };
}
