// One guard per stream service; the handshake calls it with the verified
// actor. A topic names an account, and only its owner may join.
export async function canJoin(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const topic = String(input.topic || '');
  const prefix = 'account:';
  if (!topic.startsWith(prefix)) return { result: false };
  const accountId = topic.slice(prefix.length);
  if (!accountId) return { result: false };
  const row = await io.fetch('Account', accountId);
  return { result: Boolean(row && row.ownerId === actor.id) };
}
