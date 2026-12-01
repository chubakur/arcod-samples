export async function tenant(input, io) {
  const actor = await io.actor();
  const row = await io.fetch('Tenant', String(input.tenantId || ''));
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  return { result: row };
}
