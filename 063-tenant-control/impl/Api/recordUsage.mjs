// The edge stores the event atomically and publishes it with the limit the
// meter must compare against, so the counter and the quota decision use the
// same numbers the tenant was created with.
const USAGE_METRICS = new Set(['apiCalls', 'storageGb', 'egressGb']);

export async function recordUsage(input, io) {
  const actor = await io.actor();
  const tenantId = String(input.tenantId || '');
  const metric = String(input.metric || '').trim();
  const quantity = Number(input.quantity);

  if (!USAGE_METRICS.has(metric)) return { error: 'Invalid' };
  if (!Number.isInteger(quantity) || quantity < 0 || quantity > 1000000) return { error: 'Invalid' };

  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant) return { error: 'NotFound' };
  if (tenant.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  if (tenant.status !== 'active') return { error: 'Forbidden' };

  const now = new Date();
  const period = now.toISOString().slice(0, 7);
  const row = {
    id: await io.new(),
    tenantId,
    metric,
    quantity,
    period,
    phase: 'accepted',
    createdAt: now.toISOString(),
  };
  const limit = Number(await io.get('limit:' + tenantId + ':' + metric) || 0);
  await io.insert('UsageEvent', row);
  await io.queuePublish('usage', { tenantId, metric, quantity, limit, period });
  await io.queuePublish('audit', { tenantId, action: 'usage.recorded' });
  return { result: row };
}
