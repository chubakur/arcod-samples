// ClickHouse answers by arm; a trial with no rows is a zero, not a 404.
export async function analytics(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const trialId = String(input.trialId || '');
  const trial = await io.fetch('Trial', trialId);
  if (!trial) return { error: 'NotFound' };
  const arms = await io.olapSelect('EnrollmentEvent', {
    where: { trialId },
    groupBy: ['arm'],
    metrics: [{ name: 'n', op: 'count', field: 'subjectId' }],
  });
  let armA = 0;
  let armB = 0;
  for (const row of arms || []) {
    const name = String(row.arm || '');
    if (name === String((trial.arms || [])[0] || '')) armA = Number(row.n || 0);
    if (name === String((trial.arms || [])[1] || '')) armB = Number(row.n || 0);
  }
  const diaries = await io.olapSelect('DiaryEvent', {
    where: { trialId }, metrics: [{ name: 'n', op: 'count', field: 'subjectId' }],
  });
  const aes = await io.olapSelect('AeEvent', {
    where: { trialId }, metrics: [{ name: 'n', op: 'count', field: 'subjectId' }],
  });
  const serious = await io.olapSelect('AeEvent', {
    where: { trialId, grade: { gte: 3 } }, metrics: [{ name: 'n', op: 'count', field: 'subjectId' }],
  });
  return {
    result: {
      trialId,
      enrolled: armA + armB,
      armA,
      armB,
      diaries: Number(((diaries || [])[0] || {}).n || 0),
      aes: Number(((aes || [])[0] || {}).n || 0),
      seriousAes: Number(((serious || [])[0] || {}).n || 0),
    },
  };
}
