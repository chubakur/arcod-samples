// Isolation is a query, not a filter applied after the fact: the owner id comes
// from the token, so a tenant the caller does not own is never in the answer.
export async function myTenants(input, io) {
  const actor = await io.actor();
  const rows = await io.find('Tenant', { where: { ownerId: actor.id }, limit: 200 });
  return { result: rows.items };
}
