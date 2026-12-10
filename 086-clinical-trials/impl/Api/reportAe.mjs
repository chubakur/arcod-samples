// Grade 3+ is serious. The row is written first, then the sponsor and the DSMB
// desk are mailed; the ClickHouse row is the safety signal the analytics read.
export async function reportAe(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const subjectId = String(input.subjectId || '');
  const term = String(input.term || '').trim();
  const grade = Number(input.grade || 0);
  const expected = input.expected === true;
  if (!term || !Number.isInteger(grade) || grade < 1 || grade > 5) return { error: 'Invalid' };
  const subject = await io.fetch('Subject', subjectId);
  if (!subject) return { error: 'NotFound' };
  if (String(subject.status) !== 'enrolled') return { error: 'Invalid' };
  const serious = grade >= 3;
  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Ae', {
    id,
    trialId: String(subject.trialId),
    subjectId,
    term,
    grade,
    serious,
    status: serious ? 'serious' : 'recorded',
    createdAt: now,
  });
  await io.olapAppend('AeEvent', {
    trialId: String(subject.trialId),
    subjectId,
    grade,
    serious,
    term,
    occurredAt: now,
  });
  if (serious) {
    // mail.to is one address: the sponsor and the DSMB desk each get their own
    // letter, not one comma-separated recipient the validator would refuse.
    const trial = await io.fetch('Trial', String(subject.trialId));
    const recipients = trial
      ? [String(trial.sponsorEmail), String(trial.dsmbEmail)]
      : [String(actor.email || '')];
    for (const to of recipients) {
      if (!to) continue;
      await io.mailSend({
        from: 'safety@trials.test',
        to,
        subject: 'Serious adverse event ' + id + ' (grade ' + grade + ')',
        text: 'Subject ' + subjectId + ' (' + String(subject.site) + ') reported ' + term
          + ', grade ' + grade + (expected ? ', expected' : ', unexpected') + '.' + String.fromCharCode(10),
      });
    }
  }
  return { result: { id, grade, serious, status: serious ? 'serious' : 'recorded' } };
}
