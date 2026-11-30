// One close per (account, month). The period row is the durable request; the
// consumer does the work. A repeat returns the existing row with 200, so a
// retried client call does not queue a second invoice.
const PERIOD = /^[0-9]{4}-(0[1-9]|1[0-2])$/;

export async function closePeriod(input, io) {
  const accountId = String(input.accountId || '');
  const period = String(input.period || '').trim();

  if (!PERIOD.test(period)) return { error: 'Invalid' };

  const account = accountId ? await io.fetch('Account', accountId) : null;
  if (!account) return { error: 'NotFound' };

  const [year, month] = period.split('-').map(Number);
  const from = new Date(Date.UTC(year, month - 1, 1));
  const to = new Date(Date.UTC(year, month, 1));

  const found = await io.find('Period', { where: { accountId, period }, limit: 1 });
  if (found.items.length > 0) return { result: found.items[0], status: 'existed' };

  const row = {
    id: await io.new(),
    accountId,
    period,
    from: from.toISOString(),
    to: to.toISOString(),
    invoiceId: '',
    createdAt: new Date().toISOString(),
  };
  row.status = 'queued';
  await io.insert('Period', row);
  await io.queuePublish('close', { periodId: row.id });
  return { result: row, status: 'created' };
}
