// The CSV is stored under the report id, the counters are what the sponsor
// sees, and the pack is mailed to the DSMB desk only.
export async function applyDsmb(input, io) {
  const reportId = String(input.reportId || '');
  const csv = String(input.csv || '');
  const row = await io.fetch('DsmbReport', reportId);
  if (!row) return { ok: false, skipped: true };
  if (String(row.status) === 'ready') return { ok: false, skipped: true };
  const csvKey = 'dsmb/' + reportId + '.csv';
  await io.blobPut(csvKey, csv, 'text/csv; charset=utf-8');
  await io.update('DsmbReport', reportId, {
    status: 'ready',
    subjects: Number(input.enrolled || 0),
    armA: Number(input.armA || 0),
    armB: Number(input.armB || 0),
    seriousAes: Number(input.seriousAes || 0),
    diaryEntries: Number(input.diaryEntries || 0),
    csvKey,
  });
  const trial = await io.fetch('Trial', String(row.trialId));
  if (trial && trial.dsmbEmail) {
    await io.mailSend({
      from: 'dsmb@trials.test',
      to: String(trial.dsmbEmail),
      subject: 'DSMB report ' + reportId + ' ready',
      text: 'Enrolled ' + Number(input.enrolled || 0) + ' (arm A ' + Number(input.armA || 0)
        + ', arm B ' + Number(input.armB || 0) + '), serious AEs ' + Number(input.seriousAes || 0)
        + ', diary entries ' + Number(input.diaryEntries || 0) + '.' + String.fromCharCode(10)
        + 'CSV: ' + csvKey + String.fromCharCode(10),
    });
  }
  return { ok: true, csvKey };
}
