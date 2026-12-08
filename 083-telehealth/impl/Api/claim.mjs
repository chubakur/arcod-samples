export async function claim(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Claim', String(input.claimId || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
