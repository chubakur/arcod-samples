// The public door does not keep a row: the ledger does. A duplicate code is
// the ledger's Conflict, mapped to the declared error unchanged.
export async function createProject(input, io) {
  const actor = await io.actor();
  const answer = await io.remote('LedgerApi', 'createProject', {
    name: String(input.name || ''),
    code: String(input.code || ''),
    country: String(input.country || ''),
    methodology: String(input.methodology || ''),
    ownerId: actor.id,
    // actor() carries no email claim (issue #93), so the address is the
    // caller's; ownership is still the signed-in subject.
    ownerEmail: String(input.ownerEmail || ''),
  });
  if (answer.status === 201 && answer.body) return { result: answer.body };
  if (answer.status === 409) return { error: 'Conflict' };
  if (answer.status === 400) return { error: 'Invalid' };
  throw new Error('ledger answered ' + answer.status);
}
