// The inspection verdict is the only input. The decision is idempotent: a
// redelivered event sees approved/rejected and does nothing.
export async function decidePermit(input, io) {
  const applicationId = String(input.applicationId || '');
  const row = await io.fetch('Application', applicationId);
  if (!row) return { ok: false, skipped: true };
  const status = String(row.status);
  if (status === 'approved' || status === 'rejected') return { ok: false, skipped: true };
  if (status !== 'paid') return { ok: false, skipped: true };

  const verdict = String(input.verdict || '');
  const now = new Date().toISOString();
  if (verdict === 'pass') {
    let permitNumber = String(row.permitNumber || '');
    if (!permitNumber) permitNumber = 'PM-2026-' + applicationId.replace(/-/g, '').slice(0, 6).toUpperCase();
    await io.update('Application', applicationId, {
      status: 'approved',
      permitNumber,
      reportKey: String(input.reportKey || ''),
      verdict,
      findings: String(input.findings || ''),
      inspectionState: 'done',
      updatedAt: now,
    });
    await io.mailSend({
      from: 'permits@city.test',
      to: String(row.applicantEmail),
      subject: 'Permit approved ' + permitNumber,
      text: 'Permit ' + permitNumber + ' for ' + String(row.address) + ' is approved.'
        + String.fromCharCode(10) + 'Inspection score: ' + Number(input.score || 0)
        + String.fromCharCode(10) + 'The public registry now carries it.' + String.fromCharCode(10),
    });
    return { ok: true, permitNumber };
  }

  await io.update('Application', applicationId, {
    status: 'rejected',
    reportKey: String(input.reportKey || ''),
    verdict,
    findings: String(input.findings || ''),
    inspectionState: 'done',
    updatedAt: now,
  });
  await io.mailSend({
    from: 'permits@city.test',
    to: String(row.applicantEmail),
    subject: 'Permit rejected ' + applicationId,
    text: 'The application for ' + String(row.address) + ' was rejected.'
      + String.fromCharCode(10) + 'Findings: ' + String(input.findings || 'none')
      + String.fromCharCode(10),
  });
  return { ok: true, rejected: true };
}
