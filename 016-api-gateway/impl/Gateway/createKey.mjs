export async function createKey(input, io) {
  const tenant = String(input.tenant || '').trim();
  const quota = Number(input.quotaPerMinute);
  if (tenant.length < 1 || tenant.length > 80) return { error: 'Invalid' };
  if (!Number.isInteger(quota) || quota < 1 || quota > 1000000) return { error: 'Invalid' };
  const key = 'arc_' + String(await io.new()).replace(/-/g, '').slice(0, 24);
  const createdAt = new Date().toISOString();
  const record = { tenant, quotaPerMinute: quota, active: true, createdAt };
  await io.set('key:' + key, record);
  return { result: { key, ...record } };
}
