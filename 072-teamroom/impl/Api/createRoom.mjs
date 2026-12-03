// The owner is the verified caller. A slug is the stable address; the title is
// free text. The room is born open and owns no archive yet.
export async function createRoom(input, io) {
  const actor = await io.actor();
  const title = String(input.title || '').trim();
  const slug = String(input.slug || '').trim().toLowerCase();
  if (title.length < 2 || title.length > 80) return { error: 'Invalid' };
  if (!/^[a-z0-9][a-z0-9-]{2,40}$/.test(slug)) return { error: 'Invalid' };

  const clash = await io.find('Room', { where: { slug }, limit: 1 });
  if ((clash.items || []).length) return { error: 'Conflict' };

  const now = new Date().toISOString();
  const room = {
    id: await io.new(),
    ownerId: actor.id,
    ownerEmail: String(actor.email || 'owner@teamroom.test'),
    slug,
    title,
    phase: 'open',
    commentCount: 0,
    attachmentCount: 0,
    archiveKey: '',
    archiveHash: '',
    archiveBytes: 0,
    digest: '',
    createdAt: now,
    updatedAt: now,
    archivedAt: null,
  };
  await io.insert('Room', room);
  return { result: room };
}
