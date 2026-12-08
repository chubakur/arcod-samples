export async function listQualifications(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const crewId = String(input.crewId || '');
  const crew = await io.fetch('CrewMember', crewId);
  if (!crew) return { error: 'NotFound' };
  const found = await io.find('Qualification', { where: { crewId }, limit: 50 });
  return { result: (found && found.items) || [] };
}
