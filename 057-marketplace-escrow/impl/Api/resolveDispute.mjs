// Arbitration is admin work (roles: admin is enforced before this body).
// A refund reverses the seller payout in the ledger and at the processor;
// a release puts the order back to settled. Either way the buyer hears about
// it once, and a second resolve is 409.
export async function resolveDispute(input, io) {
  const disputeId = String(input.disputeId || '');
  const refund = input.refund === true || input.refund === 'true';
  const dispute = disputeId ? await io.fetch('Dispute', disputeId) : null;
  if (!dispute) return { error: 'NotFound' };
  if (dispute.status !== 'open') return { error: 'Conflict' };

  const order = await io.fetch('Order', dispute.orderId);
  if (!order) return { error: 'NotFound' };
  if (order.status !== 'disputed') return { error: 'Conflict' };

  const now = new Date().toISOString();
  let refundRef = '';
  if (refund) {
    const reply = await io.remote('Payments', 'refund', {
      orderId: order.id,
      amountCents: Number(order.amountCents),
      currency: order.currency,
    });
    const body = reply && reply.body ? reply.body : null;
    if (!reply || reply.status !== 200 || !body || !body.ref) {
      throw new Error('refund rejected order ' + order.id + ': HTTP ' + (reply ? reply.status : 0));
    }
    refundRef = String(body.ref);
    const reversal = await io.fetch('LedgerEntry', order.id + ':refund');
    if (!reversal) {
      await io.insert('LedgerEntry', {
        id: order.id + ':refund',
        orderId: order.id,
        sellerId: order.sellerId,
        account: 'seller',
        kind: 'refund',
        amountCents: -Number(order.payoutCents),
        currency: order.currency,
        createdAt: now,
      });
    }
  }

  await io.update('Dispute', disputeId, {
    status: 'resolved',
    resolution: refund ? 'refunded' : 'released',
    resolvedAt: now,
  });
  await io.update('Order', order.id, {
    status: refund ? 'refunded' : 'settled',
    refundRef,
  });
  await io.mailSend({
    from: 'escrow@market.test',
    to: order.buyerEmail,
    subject: 'Dispute ' + (refund ? 'refunded' : 'released') + ' for order ' + order.id,
    text: 'Your dispute was ' + (refund ? 'refunded' : 'released') + '.\n'
      + 'order: ' + order.id + '\n'
      + 'amount: ' + order.amountCents + ' ' + order.currency + ' cents\n'
      + (refundRef ? 'refund ref: ' + refundRef + '\n' : ''),
  });
  return { result: { ...dispute, status: 'resolved', resolution: refund ? 'refunded' : 'released', resolvedAt: now } };
}
