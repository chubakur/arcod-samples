// Node freezes the unblinded snapshot; Python never sees SQL, only this object.
// One building report per trial keeps the pack reproducible.
export async function createDsmb(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const trialId = String(input.trialId || '');
  const trial = await io.fetch('Trial', trialId);
  if (!trial) return { error: 'NotFound' };
  const subjects = (await io.find('Subject', { where: { trialId }, limit: 500 })).items || [];
  const diaries = (await io.find('Diary', { where: { trialId }, limit: 500 })).items || [];
  const aes = (await io.find('Ae', { where: { trialId }, limit: 500 })).items || [];
  const id = await io.new();
  const now = new Date().toISOString();
  const snapshotKey = 'dsmb/' + id + '.json';
  await io.blobPut(snapshotKey, JSON.stringify({
    trial: { id: trialId, title: String(trial.title), arms: trial.arms },
    subjects: subjects.map((row) => ({
      id: String(row.id), site: String(row.site), code: String(row.code),
      arm: String(row.arm || ''), kit: String(row.kit || ''), status: String(row.status),
    })),
    diaries: diaries.map((row) => ({ subjectId: String(row.subjectId), day: Number(row.day), status: String(row.status) })),
    aes: aes.map((row) => ({ subjectId: String(row.subjectId), grade: Number(row.grade), serious: Boolean(row.serious) })),
  }), 'application/json');
  await io.insert('DsmbReport', {
    id, trialId, status: 'building', subjects: 0, armA: 0, armB: 0,
    seriousAes: 0, diaryEntries: 0, csvKey: '', createdAt: now,
  });
  await io.queuePublish('dsmb_requested', { reportId: id, snapshotKey });
  return { result: { id, status: 'building' } };
}
