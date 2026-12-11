// SQL for the hall and the money, ClickHouse for the door: an operator sees
// seats sold, tickets issued and admissions in one answer.
export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('operator')) return { error: 'Forbidden' };

  const events = await io.count('Event', { where: {} });
  const seats = await io.count('Seat', { where: {} });
  const sold = await io.count('Seat', { where: { state: 'sold' } });
  const orders = await io.count('Order', { where: { state: 'paid' } });
  const ticketed = await io.count('Ticket', { where: {} });
  const entries = await io.olapSelect('Admission', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const revenueCents = await io.aggregate('Order', {
    field: 'amountCents',
    op: 'sum',
    where: { state: 'paid' },
  });
  return {
    result: {
      events,
      seats,
      sold,
      orders,
      ticketed,
      entries: Number(((entries || [])[0] || {}).n || 0),
      revenueCents: Number(revenueCents || 0),
    },
  };
}
