// One invoice with its lines. The advertiser sees their own, the operator
// sees any.
export async function invoice(input, io) {
  const actor = await io.actor();
  const invoiceId = String(input.invoiceId || '').trim();
  const row = await io.fetch('Invoice', invoiceId);
  if (!row) return { error: 'NotFound' };
  if (row.advertiserId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const lines = await io.find('InvoiceLine', { where: { invoiceId }, order: 'campaignName asc', limit: 200 });
  return { result: { invoice: row, lines: lines.items || [] } };
}
