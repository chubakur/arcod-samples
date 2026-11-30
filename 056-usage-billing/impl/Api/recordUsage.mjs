// The inbox row is the client idempotency key: a replay returns the same row
// with 200. If an earlier attempt inserted the row but died before publishing,
// the replay publishes again instead of leaving it stuck in received.
const USAGE_METRICS = new Set(['api_calls', 'storage_gb', 'egress_gb']);

export async function recordUsage(input, io) {
  const eventId = String(input.eventId || '').trim();
  const accountId = String(input.accountId || '').trim();
  const metric = String(input.metric || '').trim();
  const quantity = Number(input.quantity);
  const when = new Date(String(input.at || ''));

  if (!eventId || eventId.length > 120) return { error: 'Invalid' };
  if (!USAGE_METRICS.has(metric)) return { error: 'Invalid' };
  if (!Number.isInteger(quantity) || quantity < 0) return { error: 'Invalid' };
  if (Number.isNaN(when.getTime())) return { error: 'Invalid' };

  const account = accountId ? await io.fetch('Account', accountId) : null;
  if (!account) return { error: 'NotFound' };
  if (account.status !== 'active') return { error: 'Conflict' };

  const found = await io.find('UsageRecord', { where: { eventId }, limit: 1 });
  if (found.items.length > 0) {
    const row = found.items[0];
    if (row.status === 'received') {
      await io.queuePublish('usage', { usageId: row.id });
    }
    return { result: row, status: 'existed' };
  }

  const row = {
    id: await io.new(),
    eventId,
    accountId,
    metric,
    quantity,
    at: when.toISOString(),
    createdAt: new Date().toISOString(),
  };
  row.status = 'received';
  await io.insert('UsageRecord', row);
  await io.queuePublish('usage', { usageId: row.id });
  return { result: row, status: 'created' };
}
