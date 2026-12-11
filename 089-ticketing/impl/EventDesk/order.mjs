// The buyer reads the order; the ticket key appears only after Python and the
// Node consumer have both finished. A buyer sees only their own order.
export async function order(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const row = await io.fetch('Order', String(input.orderId || ''));
  if (!row) return { error: 'NotFound' };
  if (!roles.includes('operator') && String(row.buyerEmail) !== String(actor.email || '')) {
    return { error: 'Forbidden' };
  }
  return { result: row };
}
