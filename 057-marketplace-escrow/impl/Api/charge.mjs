// Consumer 1. The processor mock rejects the first charge with 503; a throw is
// the retry path. A paid order is never charged twice: the status check runs
// before the call.
export async function charge(input, io) {
  const orderId = typeof input === 'string' ? input : String((input && input.orderId) || '');
  if (!orderId) return { result: false };
  const order = await io.fetch('Order', orderId);
  if (!order) return { result: false };
  if (order.status !== 'pending_payment') return { result: true };

  const reply = await io.remote('Payments', 'charge', {
    orderId,
    amountCents: Number(order.amountCents),
    currency: order.currency,
  });
  const body = reply && reply.body ? reply.body : null;
  if (!reply || reply.status !== 200 || !body || !body.ref) {
    throw new Error('charge rejected order ' + orderId + ': HTTP ' + (reply ? reply.status : 0));
  }

  const paidAt = new Date().toISOString();
  await io.update('Order', orderId, {
    status: 'paid',
    paymentRef: String(body.ref),
    paidAt,
  });
  await io.mailSend({
    from: 'escrow@market.test',
    to: order.buyerEmail,
    subject: 'Payment received for order ' + orderId,
    text: 'We received ' + order.amountCents + ' ' + order.currency + ' cents.\n'
      + 'Your money is held in escrow until the seller delivers.\n'
      + 'payment ref: ' + body.ref + '\n',
  });
  await io.queuePublish('settle', {
    orderId,
    sellerId: order.sellerId,
    buyerId: order.buyerId,
    amountCents: Number(order.amountCents),
    feeBps: Number(order.feeBps),
  });
  return { result: true };
}
