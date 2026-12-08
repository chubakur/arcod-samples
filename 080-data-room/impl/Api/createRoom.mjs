export async function createRoom(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const name = String(input.name || '').trim();
  if (!name) return { error: 'Invalid' };
  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Room', {
    id,
    name,
    ownerId: actor.id,
    ownerEmail: String(actor.email || ''),
    phase: 'open',
    docs: 0,
    bytes: 0,
    exportKey: '',
    createdAt: now,
    updatedAt: now,
  });
  return { result: { id, name, phase: 'open' } };
}
