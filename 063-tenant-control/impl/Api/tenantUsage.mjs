// Counters come from the Go meter (one HTTP read, no scan of usage events),
// seats from Postgres, limits from the kv alias the edge wrote at creation.
export async function tenantUsage(input, io) {
  const actor = await io.actor();
  const tenantId = String(input.tenantId || '');
  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant) return { error: 'NotFound' };
  if (tenant.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  let answer;
  try {
    answer = await io.remote('MeterApi', 'usageOf', { tenantId });
  } catch (error) {
    return { error: 'Unavailable' };
  }
  if (!answer || Number(answer.status) >= 400) return { error: 'Unavailable' };
  const body = answer.body == null ? answer : answer.body;
  const apiCalls = Number(body.apiCalls || 0);
  const storageGb = Number(body.storageGb || 0);
  const seatUsed = await io.count('Member', { where: { tenantId } });
  const apiLimit = Number(await io.get('limit:' + tenantId + ':apiCalls') || 0);

  return {
    result: {
      tenantId,
      apiCalls,
      storageGb,
      seatUsed,
      seatLimit: tenant.seatLimit,
      over: apiLimit > 0 && apiCalls > apiLimit,
    },
  };
}
