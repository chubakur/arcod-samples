export async function studyCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('engineer') && !roles.includes('regulator')) return { error: 'Forbidden' };
  const studyId = String(input.studyId || '');
  const row = await io.fetch('Study', studyId);
  if (!row) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('studies/' + studyId + '/allocation.csv');
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
