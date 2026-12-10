export async function settlement(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Settlement', String(input.settlementId || ''));
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: String(row.id),
      windowId: String(row.windowId),
      siteId: String(row.siteId),
      hour: Number(row.hour || 0),
      meteredWh: Number(row.meteredWh || 0),
      plannedWh: Number(row.plannedWh || 0),
      imbalanceWh: Number(row.imbalanceWh || 0),
      amountCents: Number(row.amountCents || 0),
      csvKey: String(row.csvKey || ''),
      gridRef: String(row.gridRef || ''),
      state: String(row.state || ''),
      createdAt: String(row.createdAt || ''),
    },
  };
}
