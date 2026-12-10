export async function applyDiary(input, io) {
  const diaryId = String(input.diaryId || '');
  const outcome = String(input.outcome || 'flagged');
  const note = String(input.note || '');
  const row = await io.fetch('Diary', diaryId);
  if (!row) return { ok: false, skipped: true };
  if (String(row.status) !== 'pending') return { ok: false, skipped: true };
  await io.update('Diary', diaryId, { status: outcome, note });
  await io.olapAppend('DiaryEvent', {
    trialId: String(row.trialId),
    subjectId: String(row.subjectId),
    day: Number(row.day),
    score: Number(row.score),
    outcome,
    occurredAt: new Date().toISOString(),
  });
  return { ok: true, outcome };
}
