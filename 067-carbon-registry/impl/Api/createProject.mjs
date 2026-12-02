// The public door does not keep a row: the ledger does. A duplicate code is
// the ledger's Conflict, mapped to the declared error unchanged.
//
// The owner is the signed-in caller. Both the subject and the address come
// from the verified token, so a client cannot claim someone else's project and
// the letters later go to an address the provider asserted (issue #94).
export async function createProject(input, io) {
  const actor = await io.actor();
  const email = String((actor && actor.email) || '').trim();
  if (!email || email.indexOf('@') < 1) return { error: 'Unavailable' };
  const answer = await io.remote('LedgerApi', 'createProject', {
    name: String(input.name || ''),
    code: String(input.code || ''),
    country: String(input.country || ''),
    methodology: String(input.methodology || ''),
    ownerId: actor.id,
    ownerEmail: email,
  });
  if (answer.status === 201 && answer.body) return { result: answer.body };
  if (answer.status === 409) return { error: 'Conflict' };
  if (answer.status === 400) return { error: 'Invalid' };
  throw new Error('ledger answered ' + answer.status);
}
