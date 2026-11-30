// Operator replay of the settlement message: the queue message is exactly the
// one the charge consumer sends, so the Go kv marker and the ledger ids are
// what keep the second pass a no-op.
export async function resettle(input, io) {
  const orderId = String(input.orderId || '');
  const order = orderId ? await io.fetch('Order', orderId) : null;
  if (!order) return { error: 'NotFound' };
  if (order.status !== 'paid' && order.status !== 'settled' && order.status !== 'disputed') {
    return { error: 'Conflict' };
  }
  await io.queuePublish('settle', {
    orderId: order.id,
    sellerId: order.sellerId,
    buyerId: order.buyerId,
    amountCents: Number(order.amountCents),
    feeBps: Number(order.feeBps),
  });
  return { result: order };
}
