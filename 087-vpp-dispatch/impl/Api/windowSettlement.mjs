// The operator follows one window to its settlement row.
export async function windowSettlement(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const windowId = String(input.windowId || '');
  const page = await io.find('Settlement', { where: { windowId }, limit: 1 });
  const row = ((page && page.items) || [])[0];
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
