// The live board is private to the operator: a websocket handshake asks this
// body, and an agent token is refused even though it is a valid session.
export async function canJoin(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('operator')) return { result: false };
  return { result: String(input.topic || '') === 'board' };
}
