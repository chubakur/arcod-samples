// The fee is known only after the fee desk answered, so paying before the
// assessment is Invalid; paying twice is Conflict.
export async function pay(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const applicationId = String(input.applicationId || '');
  const row = await io.fetch('Application', applicationId);
  if (!row) return { error: 'NotFound' };
  if (String(row.applicantId) !== String(actor.id)) return { error: 'Forbidden' };
  if (row.status === 'paid' || row.status === 'approved') return { error: 'Conflict' };
  if (row.status !== 'awaiting_payment') return { error: 'Invalid' };

  const amount = Number(row.feeCents || 0);
  if (amount <= 0 || !row.invoiceRef) return { error: 'Unavailable' };
  let reply = null;
  try {
    reply = await io.remote('CityPay', 'charge', { reference: String(row.invoiceRef), amountCents: amount });
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const status = Number((reply && reply.status) || 0);
  if (status < 200 || status >= 300) return { error: 'Unavailable' };
  const body = (reply && reply.body) || {};
  if (String(body.status) !== 'captured') return { error: 'Unavailable' };

  const now = new Date().toISOString();
  const paymentId = await io.new();
  await io.insert('Payment', {
    id: paymentId,
    applicationId,
    reference: String(row.invoiceRef),
    amountCents: amount,
    status: 'captured',
    receipt: String(body.receipt || ''),
    paidAt: now,
    createdAt: now,
  });
  await io.update('Application', applicationId, {
    status: 'paid',
    paidCents: amount,
    inspectionState: 'pending',
    updatedAt: now,
  });
  await io.queuePublish('permit_paid', {
    applicationId,
    kind: String(row.kind),
    zone: String(row.zone),
    areaSqm: Number(row.areaSqm || 0),
    evidenceKeys: Array.isArray(row.evidenceKeys) ? row.evidenceKeys.map(String) : [],
  });
  return { result: { id: applicationId, status: 'paid', paidCents: amount, receipt: String(body.receipt || '') } };
}
