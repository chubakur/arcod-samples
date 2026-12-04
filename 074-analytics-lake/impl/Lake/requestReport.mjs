// The request records the ask; the aggregation runs in a job, off the request
// path. A report over a lake is never built inline.
export async function requestReport(input, io) {
  const apiKey = String(input.apiKey || '').trim();
  const fromAt = String(input.fromAt || '').trim();
  const toAt = String(input.toAt || '').trim();
  if (!apiKey || !fromAt || !toAt) return { error: 'Invalid' };
  const start = Date.parse(fromAt);
  const end = Date.parse(toAt);
  if (!Number.isFinite(start) || !Number.isFinite(end) || start >= end) return { error: 'Invalid' };

  const page = await io.find('Tenant', { where: { apiKey }, limit: 1 });
  const tenant = (page.items || [])[0];
  if (!tenant) return { error: 'NotFound' };

  const id = await io.new();
  const now = new Date().toISOString();
  const row = {
    id,
    tenantId: tenant.id,
    phase: 'queued',
    fromAt: new Date(start).toISOString(),
    toAt: new Date(end).toISOString(),
    events: 0,
    actors: 0,
    bots: 0,
    reportKey: '',
    createdAt: now,
  };
  await io.insert('Report', row);
  await io.queuePublish('report_requested', {
    reportId: id,
    tenantId: tenant.id,
    fromAt: row.fromAt,
    toAt: row.toAt,
  });
  return { result: row };
}
