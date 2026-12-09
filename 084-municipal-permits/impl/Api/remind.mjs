export async function remind(input, io) {
  const applicationId = String(input.applicationId || '');
  const row = await io.fetch('Application', applicationId);
  if (!row) return { ok: false, skipped: true };
  if (Number(row.reminderSent || 0) === 1) return { ok: false, skipped: true };
  const status = String(row.status);
  if (status !== 'submitted' && status !== 'awaiting_payment') return { ok: false, skipped: true };
  const now = new Date().toISOString();
  await io.update('Application', applicationId, { reminderSent: 1, updatedAt: now });
  await io.mailSend({
    from: 'permits@city.test',
    to: String(row.applicantEmail),
    subject: 'Payment reminder ' + applicationId,
    text: 'Application ' + applicationId + ' for ' + String(row.address) + ' is still unpaid.'
      + String.fromCharCode(10),
  });
  return { ok: true };
}
