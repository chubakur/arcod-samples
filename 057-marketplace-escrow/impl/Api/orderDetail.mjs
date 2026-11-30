// Buyer, the seller of this order or an administrator. Everything else is
// 403, including the seller of a different order.
export async function orderDetail(input, io) {
  const actor = await io.actor();
  const orderId = String(input.orderId || '');
  const order = orderId ? await io.fetch('Order', orderId) : null;
  if (!order) return { error: 'NotFound' };
  if (!(await odMaySee(io, actor, order))) return { error: 'Forbidden' };
  return { result: order };
}

async function odMaySee(io, actor, order) {
  if (actor.admin) return true;
  if (order.buyerId === actor.id) return true;
  const seller = await io.fetch('Seller', order.sellerId);
  return Boolean(seller && seller.userId === actor.id);
}
