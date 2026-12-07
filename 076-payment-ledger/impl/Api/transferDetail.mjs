export async function transferDetail(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const id = String(input.transferId || '');
  if (!id) return { error: 'NotFound' };
  const row = await io.fetch('Transfer', id);
  if (!row) return { error: 'NotFound' };
  const from = await io.fetch('Account', row.fromAccountId);
  if (!from || from.ownerId !== actor.id) return { error: 'Forbidden' };
  return { result: row };
}
