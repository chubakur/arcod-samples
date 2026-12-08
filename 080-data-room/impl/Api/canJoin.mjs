// The handshake gives the guard the request that carried ?token=, so a browser
// is a member by its query token exactly like a client with the header.
export async function canJoin(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const topic = String(input.topic || '');
  const prefix = 'room:';
  if (!topic.startsWith(prefix)) return { result: false };
  const roomId = topic.slice(prefix.length);
  if (!roomId) return { result: false };
  const room = await io.fetch('Room', roomId);
  return { result: Boolean(room && room.ownerId === actor.id) };
}
