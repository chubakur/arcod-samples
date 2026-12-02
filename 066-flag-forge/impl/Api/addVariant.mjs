// Variants are only added before a publish: a live snapshot is immutable
// until the next publish, so an operator can see exactly what changed.
const FF_NAME = /^[a-z][a-z0-9_]{1,24}$/;

export async function addVariant(input, io) {
  const actor = await io.actor();
  const flagId = String(input.flagId || '');
  const name = String(input.name || '').trim().toLowerCase();
  const weight = Number(input.weight);

  if (!FF_NAME.test(name)) return { error: 'Invalid' };
  if (!Number.isInteger(weight) || weight < 1 || weight > 100) return { error: 'Invalid' };

  const flag = await io.fetch('Flag', flagId);
  if (!flag) return { error: 'NotFound' };
  if (flag.ownerId !== actor.id) return { error: 'Forbidden' };

  const existing = await io.find('Variant', { where: { flagId, name }, limit: 1 });
  if ((existing.items || []).length > 0) return { error: 'Conflict' };
  const variants = await io.find('Variant', { where: { flagId }, limit: 20 });
  const total = (variants.items || []).reduce((sum, row) => sum + Number(row.weight || 0), 0);
  if (total + weight > 100) return { error: 'Invalid' };

  const variant = {
    id: await io.new(),
    flagId,
    name,
    weight,
    control: false,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Variant', variant);
  return { result: variant };
}
