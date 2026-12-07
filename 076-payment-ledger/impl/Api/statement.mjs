export async function statement(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const id = String(input.statementId || '');
  if (!id) return { error: 'NotFound' };
  const row = await io.fetch('Statement', id);
  if (!row) return { error: 'NotFound' };
  const account = await io.fetch('Account', row.accountId);
  if (!account || account.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: row };
}
