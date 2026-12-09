export async function finishStatement(input, io) {
  const invoiceId = String(input.invoiceId || '');
  const row = await io.fetch('Invoice', invoiceId);
  if (!row) return { ok: false, skipped: true };
  if (String(row.status) !== 'building') return { ok: false, skipped: true };
  const csvKey = String(input.csvKey || '');
  await io.update('Invoice', invoiceId, {
    sessions: Number(input.sessions || 0),
    energyWh: Number(input.energyWh || 0),
    amountCents: Number(input.amountCents || 0),
    status: 'issued',
    csvKey,
  });
  const to = String(row.operatorEmail || '');
  if (to) {
    await io.mailSend({
      from: 'billing@voltgrid.test',
      to,
      subject: 'Statement ' + String(row.period),
      text: 'Your statement for ' + String(row.period) + ' is ready.' + String.fromCharCode(10)
        + 'Sessions: ' + Number(input.sessions || 0) + ', energy: ' + Number(input.energyWh || 0)
        + ' Wh, amount: ' + Number(input.amountCents || 0) + ' cents.' + String.fromCharCode(10)
        + 'CSV: ' + csvKey + String.fromCharCode(10),
    });
  }
  return { ok: true, status: 'issued' };
}
