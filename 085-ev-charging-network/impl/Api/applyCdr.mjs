// Python decided matched or disputed. The door applies it once and tells the
// station operator; a redelivered event sees a non-pending row and stops.
export async function applyCdr(input, io) {
  const cdrId = String(input.cdrId || '');
  const row = await io.fetch('Cdr', cdrId);
  if (!row) return { ok: false, skipped: true };
  if (String(row.status) !== 'pending') return { ok: false, skipped: true };
  const result = String(input.result || 'disputed');
  const status = result === 'matched' ? 'matched' : 'disputed';
  await io.update('Cdr', cdrId, {
    status,
    sessionId: String(input.sessionId || ''),
    note: String(input.note || ''),
  });
  const station = await io.fetch('Station', String(row.stationId));
  const to = station ? String(station.operatorEmail || '') : '';
  if (to) {
    await io.mailSend({
      from: 'roaming@voltgrid.test',
      to,
      subject: 'Roaming CDR ' + (status === 'matched' ? 'matched ' : 'disputed ') + String(row.externalId),
      text: 'CDR ' + String(row.externalId) + ' at station ' + String(row.stationId)
        + ' is ' + status + '.' + String.fromCharCode(10) + String(input.note || '') + String.fromCharCode(10),
    });
  }
  return { ok: true, status };
}
