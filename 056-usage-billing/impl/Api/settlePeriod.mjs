// A DateTime64 query parameter is parsed strictly: ISO with T/Z is rejected,
// so the period bounds use ClickHouse's own spelling.
const chTimeSettle = (value) => new Date(value).toISOString().replace('T', ' ').replace('Z', '');

// Consumer 2. Order matters: aggregate, price (Go), render (Python), then the
// durable writes. A retry finds the invoice by periodId and finishes the
// remaining steps; the mail is sent only while mailedAt is empty.
export async function settlePeriod(input, io) {
  const periodId = String(input.periodId || '');
  const period = periodId ? await io.fetch('Period', periodId) : null;
  if (!period) return { result: { skipped: true } };
  if (period.status === 'closed' && period.invoiceId) return { result: { skipped: true } };

  const account = await io.fetch('Account', period.accountId);
  if (!account) return { result: { skipped: true } };

  const from = chTimeSettle(period.from);
  const to = chTimeSettle(period.to);
  const rows = await io.olapSelect('UsageEvent', {
    where: { accountId: period.accountId, at: { gte: from, lt: to } },
    groupBy: ['metric'],
    metrics: [{ name: 'quantity', op: 'sum', field: 'quantity' }],
    order: 'metric asc',
    limit: 10,
  });
  const totals = { api_calls: 0, storage_gb: 0, egress_gb: 0 };
  for (const row of rows) {
    const key = String(row.metric);
    if (key in totals) totals[key] = Number(row.quantity || 0);
  }
  const apiCalls = totals.api_calls;
  const storageGb = totals.storage_gb;
  const egressGb = totals.egress_gb;

  const rated = await io.remote('RaterApi', 'rate', {
    plan: account.plan,
    apiCalls,
    storageGb,
    egressGb,
  });
  if (!rated || rated.status !== 200 || !rated.body) {
    throw new Error('rater answered ' + (rated ? rated.status : 0));
  }
  const quote = rated.body;
  const apiCents = Number(quote.apiCents || 0);
  const storageCents = Number(quote.storageCents || 0);
  const egressCents = Number(quote.egressCents || 0);
  const subtotalCents = Number(quote.subtotalCents || 0);

  let invoice = null;
  const prior = await io.find('Invoice', { where: { periodId }, limit: 1 });
  if (prior.items.length > 0) invoice = prior.items[0];
  if (!invoice) {
    invoice = {
      id: await io.new(),
      accountId: period.accountId,
      periodId,
      period: period.period,
      apiCalls,
      storageGb,
      egressGb,
      apiCents,
      storageCents,
      egressCents,
      subtotalCents,
      taxCents: 0,
      totalCents: subtotalCents,
      key: '',
      paymentRef: '',
      mailedAt: null,
      createdAt: new Date().toISOString(),
      paidAt: null,
    };
    invoice.status = 'issued';
    await io.insert('Invoice', invoice);
  }

  const invoiceId = String(invoice.id);
  const rendered = await io.remote('DocumentApi', 'render', {
    invoiceId,
    accountName: account.name,
    period: period.period,
    apiCalls,
    storageGb,
    egressGb,
    apiCents,
    storageCents,
    egressCents,
    subtotalCents,
  });
  if (!rendered || rendered.status !== 200 || !rendered.body) {
    throw new Error('documents answered ' + (rendered ? rendered.status : 0));
  }
  const body = String(rendered.body.body || '');
  const taxCents = Number(rendered.body.taxCents || 0);
  const totalCents = Number(rendered.body.totalCents || subtotalCents + taxCents);
  const key = 'invoices/' + period.accountId + '/' + period.period + '.txt';
  await io.blobPutBytes(key, Buffer.from(body, 'utf8'), 'text/plain');

  await io.update('Invoice', invoiceId, {
    apiCalls,
    storageGb,
    egressGb,
    apiCents,
    storageCents,
    egressCents,
    subtotalCents,
    taxCents,
    totalCents,
    key,
    status: 'issued',
  });
  await io.update('Period', periodId, { status: 'closed', invoiceId });

  if (!invoice.mailedAt) {
    await io.mailSend({
      from: 'billing@metering.test',
      to: account.email,
      subject: 'Invoice ' + period.period + ' for ' + account.slug,
      text: 'Your invoice for ' + period.period + ' is ready.\n'
        + 'total: ' + totalCents + ' cents (tax ' + taxCents + ').\n',
    });
    await io.update('Invoice', invoiceId, { mailedAt: new Date().toISOString() });
  }

  await io.queuePublish('invoice', { invoiceId });
  return { result: { ok: true, invoiceId } };
}
