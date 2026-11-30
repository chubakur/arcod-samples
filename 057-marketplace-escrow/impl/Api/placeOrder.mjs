// Buying takes a unit off the shelf in one guarded step (stock > 0, both the
// decrement and the sold counter travel together), then queues the charge.
// The client order id makes the POST idempotent: a replay answers the same
// order with 200 instead of holding a second unit.
export async function placeOrder(input, io) {
  const actor = await io.actor();
  const offerId = String(input.offerId || '');
  const clientOrderId = String(input.clientOrderId || '').trim();
  const buyerEmail = String(input.buyerEmail || '').trim();

  if (!offerId) return { error: 'NotFound' };
  if (!clientOrderId || clientOrderId.length > 64) return { error: 'Invalid' };
  if (!buyerEmail || !buyerEmail.includes('@') || buyerEmail.length > 160) return { error: 'Invalid' };

  const prior = await io.find('Order', {
    where: { buyerId: actor.id, clientOrderId },
    limit: 1,
  });
  if ((prior.items || []).length > 0) {
    return { result: prior.items[0], status: 'existed' };
  }

  const offer = await io.fetch('Offer', offerId);
  if (!offer) return { error: 'NotFound' };
  if (offer.status !== 'active') return { error: 'Conflict' };

  const seller = await io.fetch('Seller', offer.sellerId);
  if (!seller) return { error: 'NotFound' };
  if (seller.userId === actor.id) return { error: 'Forbidden' };

  const activeStatus = 'active';
  const taken = await io.updateWhere('Offer', { id: offerId, status: activeStatus, stock: { gt: 0 } }, {
    stock: { inc: -1 },
    sold: { inc: 1 },
  });
  if (!taken || taken.updated === 0) return { error: 'Conflict' };

  const feeBps = seller.plan === 'pro' ? 500 : 1000;
  const order = {
    id: await io.new(),
    buyerId: actor.id,
    buyerEmail,
    sellerId: seller.id,
    offerId,
    clientOrderId,
    amountCents: Number(offer.priceCents),
    feeBps,
    feeCents: 0,
    payoutCents: 0,
    currency: String(offer.currency),
    paymentRef: '',
    refundRef: '',
    statementKey: '',
    mailedAt: null,
    createdAt: new Date().toISOString(),
    paidAt: null,
    settledAt: null,
    disputedAt: null,
  };
  // A `status:` literal is read as an HTTP outcome name (#70), so the domain
  // status is assigned after the literal is built.
  order.status = 'pending_payment';
  await io.insert('Order', order);
  await io.queuePublish('charge', { orderId: order.id });
  return { result: order };
}
