// A retried fee event must not overwrite a row that already moved on.
export async function recordFee(input, io) {
  const applicationId = String(input.applicationId || '');
  const row = await io.fetch('Application', applicationId);
  if (!row) return { ok: false, skipped: true };
  if (String(row.status) !== 'submitted' || Number(row.feeCents || 0) > 0) {
    return { ok: false, skipped: true };
  }
  const now = new Date().toISOString();
  await io.update('Application', applicationId, {
    status: 'awaiting_payment',
    feeCents: Number(input.amountCents || 0),
    invoiceRef: String(input.reference || ''),
    updatedAt: now,
  });
  await io.mailSend({
    from: 'permits@city.test',
    to: String(row.applicantEmail),
    subject: 'Fee assessed ' + applicationId,
    text: 'The fee for ' + String(row.address) + ' is ' + Number(input.amountCents || 0) + ' cents.'
      + String.fromCharCode(10) + 'Invoice: ' + String(input.reference || '')
      + String.fromCharCode(10) + 'Pay it from the applicant portal.' + String.fromCharCode(10),
  });
  return { ok: true };
}
