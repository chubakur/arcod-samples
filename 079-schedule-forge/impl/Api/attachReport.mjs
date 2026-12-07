export async function attachReport(input, io) {
  const runId = String(input.runId || '');
  const reportKey = String(input.reportKey || '');
  if (!runId || !reportKey) return { result: { updated: false } };
  const run = await io.fetch('ScheduleRun', runId);
  if (!run) return { result: { updated: false } };
  await io.update('ScheduleRun', runId, {
    reportKey,
    qualityPct: Number(input.qualityPct || 0),
  });
  const schedule = await io.fetch('Schedule', String(run.scheduleId || ''));
  const email = schedule ? String(schedule.ownerEmail || '') : '';
  if (email) {
    await io.mailSend({
      from: 'scheduler@forge.test',
      to: email,
      subject: 'Delivery report ready',
      text: 'Run ' + runId + ': quality ' + String(input.qualityPct || 0)
        + '%, retry overhead ' + String(input.retryOverhead || 0)
        + ' attempt(s). Report: ' + reportKey + String.fromCharCode(10),
    });
  }
  return { result: { updated: true, reportKey } };
}
