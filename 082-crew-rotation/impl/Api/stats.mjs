export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const crew = await io.count('CrewMember', {});
  const rotations = await io.count('Rotation', {});
  const published = await io.count('Rotation', { where: { status: 'published' } });
  const blocked = await io.count('Rotation', { where: { status: 'blocked' } });
  const violations = await io.count('LegalityCheck', {});
  const blockMinutes = await io.aggregate('Rotation', { field: 'blockMinutes', op: 'sum' });
  return { result: { crew, rotations, published, blocked, violations, blockMinutes } };
}
