export async function statementFile(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('distributor') && !roles.includes('accountant')) return { error: 'Forbidden' };

  const period = String(input.period || '');
  const key = 'statements/' + period + '/royalties.csv';
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
