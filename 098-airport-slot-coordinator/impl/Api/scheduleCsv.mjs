export async function scheduleCsv(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const seasonId = String(input.seasonId || '').trim();
  if (!seasonId) return { error: 'Invalid' };
  const season = await io.fetch('Season', seasonId);
  if (!season) return { error: 'NotFound' };
  if (String(season.state || '') !== 'published') return { error: 'NotFound' };
  const bytes = await io.blobGetBytes('schedules/' + seasonId + '.csv');
  if (!bytes || bytes.length === 0) return { error: 'NotFound' };
  return { result: bytes };
}
