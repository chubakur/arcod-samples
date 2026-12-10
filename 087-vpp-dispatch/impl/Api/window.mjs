export async function window(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Window', String(input.windowId || ''));
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: String(row.id),
      siteId: String(row.siteId),
      hour: Number(row.hour || 0),
      planKw: Number(row.planKw || 0),
      totalWh: Number(row.totalWh || 0),
      readings: Number(row.readings || 0),
      snapshotKey: String(row.snapshotKey || ''),
      state: String(row.state || ''),
      createdAt: String(row.createdAt || ''),
    },
  };
}
