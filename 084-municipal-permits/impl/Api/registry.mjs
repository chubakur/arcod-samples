export async function registry(input, io) {
  const zone = String(input.zone || '');
  const where = zone ? { status: 'approved', zone } : { status: 'approved' };
  const page = await io.find('Application', { where, order: 'updatedAt desc', limit: 50 });
  const rows = (page && page.items) || [];
  const items = rows.map((row) => ({
    permitNumber: String(row.permitNumber || ''),
    kind: String(row.kind || ''),
    zone: String(row.zone || ''),
    address: String(row.address || ''),
    areaSqm: Number(row.areaSqm || 0),
    approvedAt: String(row.updatedAt || ''),
  }));
  const total = await io.count('Application', { where });
  return { result: { items, total } };
}
