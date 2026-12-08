export async function registerParties(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const parties = input.parties;
  if (!Array.isArray(parties) || parties.length === 0) return { error: 'Invalid' };
  for (const party of parties) {
    if (!party || typeof party.name !== 'string' || !party.name.trim()) return { error: 'Invalid' };
  }
  await io.blobPut('parties/denied.json', JSON.stringify({ parties }), 'application/json');
  return { result: { ok: true } };
}
