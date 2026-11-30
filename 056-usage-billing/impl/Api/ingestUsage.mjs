// Consumer 1. The inbox row is the guard: a redelivered message sees `stored`
// and stops, so a retry does not append a second analytical row.
export async function ingestUsage(input, io) {
  const usageId = String(input.usageId || '');
  const record = usageId ? await io.fetch('UsageRecord', usageId) : null;
  if (!record) return { result: { skipped: true } };
  if (record.status === 'stored') return { result: { skipped: true } };

  await io.olapAppend('UsageEvent', {
    id: record.id,
    accountId: record.accountId,
    metric: record.metric,
    quantity: Number(record.quantity),
    at: new Date(record.at).toISOString(),
  });
  await io.update('UsageRecord', record.id, { status: 'stored' });
  return { result: { skipped: false } };
}
