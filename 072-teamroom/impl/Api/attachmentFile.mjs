// The bytes come back from the object store unchanged; the row must belong to
// the room named in the path and the caller must be a member.
export async function attachmentFile(input, io) {
  const actor = await io.actor();
  const roomId = String(input.roomId || '');
  const attachmentId = String(input.attachmentId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) {
    const member = await io.count('Member', { where: { roomId, userId: actor.id } });
    if (!member) return { error: 'Forbidden' };
  }
  const row = await io.fetch('Attachment', attachmentId);
  if (!row || row.roomId !== roomId) return { error: 'NotFound' };
  const bytes = await io.blobGetBytes(row.blobKey);
  if (bytes === null) return { error: 'NotFound' };
  return { result: Buffer.from(bytes) };
}
