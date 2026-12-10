// Go closed the window. The row keeps the totals; a settlement row opens for
// the Settler with the tariff and both S3 keys.
export async function applyWindowClosed(input, io) {
  const windowId = String(input.windowId || '');
  const row = await io.fetch('Window', windowId);
  if (!row) return { ok: false, reason: 'window_missing' };
  if (String(row.state) !== 'open') return { ok: false, skipped: true };
  const totalWh = Number(input.totalWh || 0);
  const readings = Number(input.readings || 0);
  const snapshotKey = String(input.snapshotKey || '');
  await io.update('Window', windowId, { totalWh, readings, snapshotKey, state: 'closed' });
  const site = await io.fetch('Site', String(row.siteId));
  if (!site) return { ok: false, reason: 'site_missing' };
  const settlementId = await io.new();
  const now = new Date().toISOString();
  await io.insert('Settlement', {
    id: settlementId,
    windowId,
    siteId: String(row.siteId),
    hour: Number(row.hour || 0),
    meteredWh: totalWh,
    plannedWh: 0,
    imbalanceWh: 0,
    amountCents: 0,
    csvKey: '',
    gridRef: '',
    state: 'pricing',
    createdAt: now,
  });
  await io.queuePublish('settle_requested', {
    settlementId,
    windowId,
    siteId: String(row.siteId),
    hour: Number(row.hour || 0),
    snapshotKey,
    planKey: String(row.planKey || site.planKey || ''),
    totalWh,
    tariffCentsPerKwh: Number(site.tariffCentsPerKwh || 0),
    occurredAt: now,
  });
  return { ok: true, settlementId };
}
