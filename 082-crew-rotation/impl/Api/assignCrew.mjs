// An assignment is a roster slot, not a legality decision: Go checks it later.
// The crew member is looked up by the code a dispatcher typed.
export async function assignCrew(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const rotationId = String(input.rotationId || '');
  const crewCode = String(input.crewCode || '').trim().toUpperCase();
  const role = String(input.role || '').trim();
  const rotation = await io.fetch('Rotation', rotationId);
  if (!rotation) return { error: 'NotFound' };
  if (rotation.status !== 'draft') return { error: 'Conflict' };
  if (!['captain', 'firstOfficer', 'cabin'].includes(role)) return { error: 'Invalid' };

  const found = await io.find('CrewMember', { where: { code: crewCode }, limit: 1 });
  const crew = ((found && found.items) || [])[0];
  if (!crew) return { error: 'NotFound' };

  const taken = await io.find('Assignment', { where: { rotationId, crewId: crew.id }, limit: 1 });
  if (((taken && taken.items) || []).length > 0) return { error: 'Conflict' };

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Assignment', {
    id,
    rotationId,
    crewId: crew.id,
    crewCode: crew.code,
    role,
    dutyMinutes: Number(rotation.dutyMinutes || 0),
    status: 'assigned',
    createdAt: now,
  });
  return { result: { id, rotationId, crewCode: crew.code, status: 'assigned' } };
}
