// The auditor is a separate runtime: this edge forwards the tenant id, and the
// Python counters answer. A 4xx from it is not an edge 500.
export async function tenantAudit(input, io) {
  const actor = await io.actor();
  const tenantId = String(input.tenantId || '');
  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant) return { error: 'NotFound' };
  if (tenant.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  let answer;
  try {
    answer = await io.remote('AuditApi', 'totals', { tenantId });
  } catch (error) {
    return { error: 'Unavailable' };
  }
  if (!answer) return { error: 'Unavailable' };
  if (Number(answer.status) >= 500) return { error: 'Unavailable' };
  if (Number(answer.status) >= 400) return { error: 'Unavailable' };
  const body = answer.body == null ? answer : answer.body;
  return {
    result: {
      tenantId,
      invites: Number(body.invites || 0),
      accepted: Number(body.accepted || 0),
      usageEvents: Number(body.usageEvents || 0),
    },
  };
}
