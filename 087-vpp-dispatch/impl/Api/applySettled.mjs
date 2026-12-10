// Python priced the hour and the grid operator accepted it. The settlement is
// final, the window is settled, the operator gets the letter, and the live
// board hears it. A repeat is a no-op.
export async function applySettled(input, io) {
  const settlementId = String(input.settlementId || '');
  const row = await io.fetch('Settlement', settlementId);
  if (!row) return { ok: false, reason: 'settlement_missing' };
  if (String(row.state) === 'ready') return { ok: false, skipped: true };
  const meteredWh = Number(input.meteredWh || 0);
  const plannedWh = Number(input.plannedWh || 0);
  const imbalanceWh = Number(input.imbalanceWh || 0);
  const amountCents = Number(input.amountCents || 0);
  const csvKey = String(input.csvKey || '');
  const gridRef = String(input.gridRef || '');
  await io.update('Settlement', settlementId, {
    meteredWh, plannedWh, imbalanceWh, amountCents, csvKey, gridRef, state: 'ready',
  });
  await io.update('Window', String(row.windowId), { state: 'settled' });
  const site = await io.fetch('Site', String(row.siteId));
  if (site && site.ownerEmail) {
    const verb = amountCents >= 0 ? 'charge' : 'credit';
    await io.mailSend({
      from: 'dispatch@vpp.test',
      to: String(site.ownerEmail),
      subject: 'Settlement ' + settlementId + ': ' + verb + ' ' + Math.abs(amountCents) + ' cents',
      text: 'Site ' + String(site.code) + ', hour ' + Number(row.hour || 0)
        + ': metered ' + meteredWh + ' Wh, nominated ' + plannedWh + ' Wh, imbalance '
        + imbalanceWh + ' Wh, ' + verb + ' ' + Math.abs(amountCents) + ' cents.'
        + String.fromCharCode(10) + 'Grid reference: ' + gridRef + String.fromCharCode(10),
    });
  }
  await io.publish('board', {
    kind: 'settled',
    refId: settlementId,
    detail: 'hour ' + Number(row.hour || 0) + ' imbalance ' + imbalanceWh + ' Wh',
    occurredAt: new Date().toISOString(),
  });
  return { ok: true };
}
