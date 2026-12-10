export async function dsmbReport(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const reportId = String(input.reportId || '');
  const row = await io.fetch('DsmbReport', reportId);
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: String(row.id), trialId: String(row.trialId), status: String(row.status),
      subjects: Number(row.subjects || 0), armA: Number(row.armA || 0), armB: Number(row.armB || 0),
      seriousAes: Number(row.seriousAes || 0), diaryEntries: Number(row.diaryEntries || 0),
      csvKey: String(row.csvKey || ''), createdAt: String(row.createdAt),
    },
  };
}
