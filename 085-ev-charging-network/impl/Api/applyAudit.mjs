// A pass settles the money; a review keeps the row but flags it. The status
// guard makes a redelivered audit event a no-op, not a second mail.
export async function applyAudit(input, io) {
  const sessionId = String(input.sessionId || '');
  const row = await io.fetch('Session', sessionId);
  if (!row) return { ok: false, skipped: true };
  if (String(row.status) !== 'completed') return { ok: false, skipped: true };
  const verdict = String(input.verdict || 'review');
  const notes = String(input.notes || '');
  const now = new Date().toISOString();
  const status = verdict === 'pass' ? 'settled' : 'review';
  await io.update('Session', sessionId, {
    status,
    auditVerdict: verdict,
    auditNotes: notes,
    auditKey: String(input.auditKey || ''),
    endedAt: String(row.endedAt || now),
  });
  const to = String(row.driverEmail || '');
  if (to) {
    const subject = verdict === 'pass'
      ? 'Charging receipt ' + sessionId
      : 'Charging session under review ' + sessionId;
    const text = verdict === 'pass'
      ? 'Session ' + sessionId + ' closed at ' + Number(row.energyWh || 0) + ' Wh, '
        + Number(row.priceCents || 0) + ' cents.' + String.fromCharCode(10)
      : 'Session ' + sessionId + ' is under review: ' + notes + String.fromCharCode(10);
    await io.mailSend({ from: 'billing@voltgrid.test', to, subject, text });
  }
  return { ok: true, status };
}
