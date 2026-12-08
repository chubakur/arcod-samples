export async function getCrew(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const code = String(input.code || '').trim().toUpperCase();
  const found = await io.find('CrewMember', { where: { code }, limit: 1 });
  const row = ((found && found.items) || [])[0];
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
