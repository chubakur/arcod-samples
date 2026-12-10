export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const trialId = String(input.trialId || '');
  const trial = await io.fetch('Trial', trialId);
  if (!trial) return { error: 'NotFound' };
  const subjects = await io.count('Subject', { where: { trialId } });
  const enrolled = await io.count('Subject', { where: { trialId, status: 'enrolled' } });
  const diaries = await io.count('Diary', { where: { trialId } });
  const aes = await io.count('Ae', { where: { trialId } });
  const seriousAes = await io.count('Ae', { where: { trialId, serious: true } });
  return { result: { subjects, enrolled, diaries, aes, seriousAes } };
}
