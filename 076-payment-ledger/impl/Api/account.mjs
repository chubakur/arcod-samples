export async function account(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const id = String(input.accountId || '');
  if (!id) return { error: 'NotFound' };
  const row = await io.fetch('Account', id);
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: row };
}
