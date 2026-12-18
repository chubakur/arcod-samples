export async function listReports(input, io) {
  const status = input.status == null ? '' : String(input.status).trim();
  const raw = input.limit == null ? 50 : Number(input.limit);
  const limit = Number.isInteger(raw) && raw > 0 ? Math.min(200, raw) : 50;
  const where = {};
  if (status) where.status = status;
  const page = await io.find('Report', { where, order: 'createdAt desc', limit });
  return { result: { items: page.items || [], next: page.next || null } };
}
