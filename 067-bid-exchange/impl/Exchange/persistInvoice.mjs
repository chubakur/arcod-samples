// The invoice is one row plus its lines, and both are written here because
// the SQL migration owner is this service. The (advertiserId, day) lookup makes
// a redelivery a no-op instead of a duplicate.
export async function persistInvoice(input, io) {
  const invoiceId = String(input.invoiceId || '').trim();
  const advertiserId = String(input.advertiserId || '').trim();
  const day = String(input.day || '').trim();
  if (!invoiceId || !advertiserId || !day) return { result: { persisted: false } };

  const existing = await io.find('Invoice', { where: { advertiserId, day }, limit: 1 });
  if ((existing.items || []).length > 0) {
    return { result: { persisted: false, duplicate: true, invoiceId: existing.items[0].id } };
  }

  const now = new Date().toISOString();
  await io.insert('Invoice', {
    id: invoiceId,
    advertiserId,
    advertiserEmail: String(input.advertiserEmail || 'advertiser@bid-exchange.test'),
    day,
    state: 'issued',
    impressions: Number(input.impressions || 0),
    clicks: Number(input.clicks || 0),
    totalCents: Number(input.totalCents || 0),
    csvKey: String(input.csvKey || ''),
    createdAt: now,
  });

  const lines = Array.isArray(input.lines) ? input.lines : [];
  for (const line of lines) {
    await io.insert('InvoiceLine', {
      id: await io.new(),
      invoiceId,
      campaignId: String(line.campaignId || ''),
      campaignName: String(line.campaignName || ''),
      impressions: Number(line.impressions || 0),
      clicks: Number(line.clicks || 0),
      totalCents: Number(line.totalCents || 0),
    });
  }

  await io.queuePublish('invoice_issued', { invoiceId, advertiserId, day });
  return { result: { persisted: true, invoiceId, lines: lines.length } };
}
