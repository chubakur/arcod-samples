export async function season(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const seasonId = String(input.seasonId || '').trim();
  if (!seasonId) return { error: 'Invalid' };
  const row = await io.fetch('Season', seasonId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
