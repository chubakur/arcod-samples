// Enrollment is a row plus one queue message. The arm is not known here, so a
// site cannot influence it, and the code is unique inside the trial.
export async function enrollSubject(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const trialId = String(input.trialId || '');
  const site = String(input.site || '');
  const code = String(input.code || '').trim();
  const initials = String(input.initials || '').trim();
  if (!trialId || !site || !code || !initials) return { error: 'Invalid' };

  const trial = await io.fetch('Trial', trialId);
  if (!trial) return { error: 'NotFound' };
  const sites = Array.isArray(trial.sites) ? trial.sites.map(String) : [];
  if (!sites.includes(site)) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  try {
    await io.insert('Subject', {
      id,
      trialId,
      site,
      code,
      initials,
      siteEmail: String(actor.email || 'site@example.com'),
      arm: '',
      kit: '',
      status: 'screening',
      createdAt: now,
      enrolledAt: null,
    });
  } catch (err) {
    return { error: 'Conflict' };
  }
  await io.queuePublish('randomize_requested', {
    subjectId: id,
    trialId,
    site,
    scheduleKey: 'schedules/' + trialId + '/' + site + '.json',
  });
  return { result: { id, trialId, site, code, initials, kit: '', status: 'screening', createdAt: now, enrolledAt: null } };
}
