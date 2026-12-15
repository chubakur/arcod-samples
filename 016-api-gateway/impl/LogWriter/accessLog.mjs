export async function accessLog(input, io) {
  const tenant = String(input.tenant || '').trim();
  const limit = Number(input.limit == null ? 20 : input.limit);
  if (tenant.length < 1) return { error: 'Invalid' };
  if (!Number.isInteger(limit) || limit < 1 || limit > 200) return { error: 'Invalid' };
  const rows = await io.olapSelect('AccessLog', {
    where: { tenant },
    order: 'at desc',
    limit,
  });
  return { result: rows };
}
