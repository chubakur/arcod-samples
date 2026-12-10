// The draw is once per subject: a redelivered event is a no-op, not a second kit.
export async function applyRandomized(input, io) {
  const subjectId = String(input.subjectId || '');
  const arm = String(input.arm || '');
  const kit = String(input.kit || '');
  const row = await io.fetch('Subject', subjectId);
  if (!row) return { ok: false, skipped: true };
  if (String(row.status) !== 'screening') return { ok: false, skipped: true };
  const now = new Date().toISOString();
  await io.update('Subject', subjectId, { arm, kit, status: 'enrolled', enrolledAt: now });
  await io.olapAppend('EnrollmentEvent', {
    trialId: String(row.trialId),
    subjectId,
    site: String(row.site),
    arm,
    occurredAt: now,
  });
  const to = String(row.siteEmail || '');
  if (to) {
    await io.mailSend({
      from: 'randomization@trials.test',
      to,
      subject: 'Subject ' + String(row.code) + ' randomized: kit ' + kit,
      text: 'Subject ' + String(row.code) + ' at ' + String(row.site)
        + ' is enrolled with kit ' + kit + '.' + String.fromCharCode(10)
        + 'The arm stays sealed until the DSMB unblinds.' + String.fromCharCode(10),
    });
  }
  return { ok: true, kit };
}
