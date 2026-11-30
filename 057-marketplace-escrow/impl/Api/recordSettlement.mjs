// Consumer 2. The split arrives computed from the Go service; this body only
// records it. Every step is guarded by a row that already carries the answer:
// the ledger ids are deterministic, the payout row is unique per order, the
// statement key lives on the order. A redelivery finishes a half-done job
// instead of paying twice; the processor deduplicates the payout by order id.
export async function recordSettlement(input, io) {
  const orderId = String(input.orderId || '');
  const feeCents = Number(input.feeCents || 0);
  const payoutCents = Number(input.payoutCents || 0);
  const order = orderId ? await io.fetch('Order', orderId) : null;
  if (!order) return { result: { skipped: true } };
  if (order.status !== 'paid') return { result: { skipped: true } };
  if (feeCents < 0 || payoutCents < 0 || feeCents + payoutCents !== Number(order.amountCents)) {
    throw new Error('split does not add up for order ' + orderId);
  }

  const now = new Date().toISOString();
  const seller = await io.fetch('Seller', order.sellerId);
  if (!seller) return { result: { skipped: true } };
  const offer = await io.fetch('Offer', order.offerId);

  await rsLedger(io, {
    id: orderId + ':fee',
    orderId,
    sellerId: order.sellerId,
    account: 'platform',
    kind: 'fee',
    amountCents: feeCents,
    currency: order.currency,
    createdAt: now,
  });
  await rsLedger(io, {
    id: orderId + ':payout',
    orderId,
    sellerId: order.sellerId,
    account: 'seller',
    kind: 'payout',
    amountCents: payoutCents,
    currency: order.currency,
    createdAt: now,
  });

  const rendered = await io.remote('StatementApi', 'render', {
    sellerName: seller.displayName,
    orderId,
    offerTitle: offer ? offer.title : '',
    amountCents: Number(order.amountCents),
    feeCents,
    payoutCents,
    currency: order.currency,
  });
  if (!rendered || rendered.status !== 200 || !rendered.body || !rendered.body.body) {
    throw new Error('statement service answered ' + (rendered ? rendered.status : 0));
  }
  const text = String(rendered.body.body);
  const key = 'statements/' + order.sellerId + '/' + orderId + '.txt';
  await io.blobPutBytes(key, Buffer.from(text, 'utf8'), 'text/plain');

  let payoutRef = '';
  const prior = await io.find('Payout', { where: { orderId }, limit: 1 });
  if ((prior.items || []).length > 0) {
    payoutRef = String(prior.items[0].ref);
  } else {
    const reply = await io.remote('Payments', 'payout', {
      orderId,
      sellerId: order.sellerId,
      amountCents: payoutCents,
      currency: order.currency,
    });
    const body = reply && reply.body ? reply.body : null;
    if (!reply || reply.status !== 200 || !body || !body.ref) {
      throw new Error('payout rejected order ' + orderId + ': HTTP ' + (reply ? reply.status : 0));
    }
    payoutRef = String(body.ref);
    await io.insert('Payout', {
      id: orderId,
      orderId,
      sellerId: order.sellerId,
      amountCents: payoutCents,
      ref: payoutRef,
      status: 'sent',
      createdAt: now,
    });
  }

  await io.update('Order', orderId, {
    status: 'settled',
    feeCents,
    payoutCents,
    statementKey: key,
    settledAt: now,
  });

  if (!order.mailedAt) {
    await io.mailSend({
      from: 'escrow@market.test',
      to: seller.email,
      subject: 'Payout for order ' + orderId,
      text: 'Order ' + orderId + ' was settled.\n'
        + 'gross: ' + order.amountCents + ' cents\n'
        + 'fee: ' + feeCents + ' cents\n'
        + 'payout: ' + payoutCents + ' cents (' + payoutRef + ')\n'
        + 'statement: ' + key + '\n',
    });
    await io.update('Order', orderId, { mailedAt: new Date().toISOString() });
  }

  return { result: { settled: true, payoutRef, statementKey: key } };
}

async function rsLedger(io, row) {
  const existing = await io.fetch('LedgerEntry', row.id);
  if (existing) return;
  await io.insert('LedgerEntry', row);
}
