// The owner and every member may read the room. The address of the owner is
// not part of the public view.
export async function showRoom(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) {
    const member = await io.count('Member', { where: { roomId, userId: actor.id } });
    if (!member) return { error: 'Forbidden' };
  }
  return {
    result: {
      id: room.id,
      ownerId: room.ownerId,
      slug: room.slug,
      title: room.title,
      phase: room.phase,
      commentCount: Number(room.commentCount || 0),
      attachmentCount: Number(room.attachmentCount || 0),
      archiveKey: String(room.archiveKey || ''),
      archiveHash: String(room.archiveHash || ''),
      archiveBytes: Number(room.archiveBytes || 0),
      digest: String(room.digest || ''),
      createdAt: room.createdAt,
      updatedAt: room.updatedAt,
      archivedAt: room.archivedAt || null,
    },
  };
}
