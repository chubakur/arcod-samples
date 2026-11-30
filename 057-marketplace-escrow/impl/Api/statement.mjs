// The download is the exact bytes the Python service laid out and the
// settlement consumer stored; an unsettled order has no statement yet (409).
export async function statement(input, io) {
  const actor = await io.actor();
  const orderId = String(input.orderId || '');
  const order = orderId ? await io.fetch('Order', orderId) : null;
  if (!order) return { error: 'NotFound' };
  if (!(await stMaySee(io, actor, order))) return { error: 'Forbidden' };
  if (!order.statementKey) return { error: 'Conflict' };
  const bytes = await io.blobGetBytes(order.statementKey);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}

async function stMaySee(io, actor, order) {
  if (actor.admin) return true;
  if (order.buyerId === actor.id) return true;
  const seller = await io.fetch('Seller', order.sellerId);
  return Boolean(seller && seller.userId === actor.id);
}
