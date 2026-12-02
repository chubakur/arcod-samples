// The operator view of the durable row: the edge reads the Redis snapshot,
// this route reads Postgres and is owner-only.
export async function flag(input, io) {
  const actor = await io.actor();
  const flagKey = String(input.flagKey || '');
  const found = await io.find('Flag', { where: { key: flagKey }, limit: 1 });
  const row = (found.items || [])[0];
  if (!row) return { error: 'NotFound' };
  if (row.ownerId !== actor.id) return { error: 'Forbidden' };

  const variants = await io.find('Variant', { where: { flagId: row.id }, order: 'weight desc', limit: 20 });
  const rules = await io.find('Rule', { where: { flagId: row.id }, order: 'priority asc', limit: 50 });
  return { result: { flag: row, variants: variants.items || [], rules: rules.items || [] } };
}
