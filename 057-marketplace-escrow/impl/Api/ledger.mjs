// The money trail of one order, oldest first: fee and payout on settlement,
// a negative refund entry when arbitration reverses the payout.
export async function ledger(input, io) {
  const actor = await io.actor();
  const orderId = String(input.orderId || '');
  const order = orderId ? await io.fetch('Order', orderId) : null;
  if (!order) return { error: 'NotFound' };
  if (!(await lgMaySee(io, actor, order))) return { error: 'Forbidden' };
  const page = await io.find('LedgerEntry', { where: { orderId }, order: 'createdAt asc', limit: 50 });
  return { result: page.items || [] };
}

async function lgMaySee(io, actor, order) {
  if (actor.admin) return true;
  if (order.buyerId === actor.id) return true;
  const seller = await io.fetch('Seller', order.sellerId);
  return Boolean(seller && seller.userId === actor.id);
}
