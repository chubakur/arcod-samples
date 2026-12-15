export async function scheduleFile(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('adjuster') && !roles.includes('auditor')) return { error: 'Forbidden' };
  const claimId = String(input.claimId || '');
  const row = await io.fetch('Claim', claimId);
  if (!row) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('reserves/' + claimId + '.csv');
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
