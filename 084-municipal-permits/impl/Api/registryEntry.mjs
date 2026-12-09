export async function registryEntry(input, io) {
  const permitNumber = String(input.permitNumber || '');
  const page = await io.find('Application', { where: { status: 'approved', permitNumber }, limit: 1 });
  const row = ((page && page.items) || [])[0];
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      permitNumber: String(row.permitNumber || ''),
      kind: String(row.kind || ''),
      zone: String(row.zone || ''),
      address: String(row.address || ''),
      areaSqm: Number(row.areaSqm || 0),
      approvedAt: String(row.updatedAt || ''),
    },
  };
}
