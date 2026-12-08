export async function audit(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roomId = String(input.roomId || '');
  const room = await io.fetch('Room', roomId);
  if (!room) return { error: 'NotFound' };
  if (room.ownerId !== actor.id) return { error: 'Forbidden' };
  const rows = await io.olapSelect('AuditEvent', {
    where: { roomId },
    order: 'at desc',
    limit: 100,
  });
  return { result: rows || [] };
}
