// The letter is Node's job on purpose: Python wrote the invoice, Node owns
// the mail capability in this system. A redelivery is a no-op.
export async function deliverInvoice(input, io) {
  const invoiceId = String(input.invoiceId || '').trim();
  if (!invoiceId) return { result: { delivered: false } };

  const invoice = await io.fetch('Invoice', invoiceId);
  if (!invoice) return { result: { delivered: false } };
  if (String(invoice.state) === 'delivered') return { result: { delivered: false, duplicate: true } };

  const lines = await io.find('InvoiceLine', { where: { invoiceId }, order: 'campaignName asc', limit: 200 });
  const rows = (lines.items || []).map((line) => '  ' + String(line.campaignName || '') + ': '
    + Number(line.impressions || 0) + ' impressions, ' + Number(line.clicks || 0) + ' clicks, '
    + Number(line.totalCents || 0) + ' cents');
  const text = [
    'Invoice for ' + String(invoice.day || ''),
    'Total: ' + Number(invoice.totalCents || 0) + ' cents',
    'CSV: ' + String(invoice.csvKey || ''),
    'Lines:',
  ].concat(rows).join(String.fromCharCode(10)) + String.fromCharCode(10);

  await io.mailSend({
    from: 'billing@bid-exchange.test',
    to: String(invoice.advertiserEmail || 'advertiser@bid-exchange.test'),
    subject: 'Invoice ' + String(invoice.day || ''),
    text,
  });
  await io.update('Invoice', invoiceId, { state: 'delivered', deliveredAt: new Date().toISOString() });
  return { result: { delivered: true, totalCents: Number(invoice.totalCents || 0) } };
}
