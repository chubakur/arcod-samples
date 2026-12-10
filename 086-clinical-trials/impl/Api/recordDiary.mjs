export async function recordDiary(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const subjectId = String(input.subjectId || '');
  const day = Number(input.day || 0);
  const score = Number(input.score || 0);
  if (!Number.isInteger(day) || !Number.isInteger(score) || score < 0 || score > 100) return { error: 'Invalid' };
  const row = await io.fetch('Subject', subjectId);
  if (!row) return { error: 'NotFound' };
  if (String(row.status) !== 'enrolled') return { error: 'Invalid' };
  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Diary', {
    id,
    trialId: String(row.trialId),
    subjectId,
    day,
    score,
    status: 'pending',
    note: '',
    createdAt: now,
  });
  await io.queuePublish('diary_received', { diaryId: id, day, score });
  return { result: { id, status: 'pending' } };
}
