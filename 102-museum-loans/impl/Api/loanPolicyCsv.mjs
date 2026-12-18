export async function loanPolicyCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('registrar') && !roles.includes('admin')) return { error: 'Forbidden' };
  const loanId = String(input.loanId || '').trim();
  if (!loanId) return { error: 'Invalid' };
  const row = await io.fetch('Loan', loanId);
  if (!row) return { error: 'NotFound' };
  const key = String(row.policyCsvKey || '');
  if (String(row.state || '') !== 'insured' || !key) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(key);
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
