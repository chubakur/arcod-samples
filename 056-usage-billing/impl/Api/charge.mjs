// Consumer 3. The mock payment processor rejects the first call with 503, so
// a throw is the intended retry path. A paid invoice is never charged twice.
export async function charge(input, io) {
  const invoiceId = String(input.invoiceId || '');
  const invoice = invoiceId ? await io.fetch('Invoice', invoiceId) : null;
  if (!invoice) return { result: { skipped: true } };
  if (invoice.status === 'paid') return { result: { skipped: true } };

  const reply = await io.remote('Payments', 'charge', {
    invoiceId,
    amountCents: Number(invoice.totalCents),
    currency: 'EUR',
  });
  const result = reply && reply.body ? reply.body : reply;
  if (!reply || reply.status !== 200 || !result || !result.ref) {
    throw new Error('payment rejected invoice ' + invoiceId + ': HTTP ' + (reply ? reply.status : 0));
  }

  await io.update('Invoice', invoiceId, {
    status: 'paid',
    paymentRef: String(result.ref),
    paidAt: new Date().toISOString(),
  });
  return { result: { ok: true, ref: String(result.ref) } };
}
