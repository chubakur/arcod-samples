// The snapshot the Go archiver wrote, served as markdown.
export async function archiveFile(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) {
    const member = await io.count('Member', { where: { roomId, userId: actor.id } });
    if (!member) return { error: 'Forbidden' };
  }
  if (!room.archiveKey) return { error: 'Unavailable' };
  const bytes = await io.blobGetBytes(room.archiveKey);
  if (bytes === null) return { error: 'Unavailable' };
  return { result: Buffer.from(bytes) };
}
