// A rule is an equality match on one request attribute. Priority decides the
// order; the edge stops at the first match. A rule must name a variant that
// already exists, so a typo cannot silently route traffic to "off".
export async function addRule(input, io) {
  const actor = await io.actor();
  const flagId = String(input.flagId || '');
  const priority = Number(input.priority);
  const attribute = String(input.attribute || '').trim();
  const value = String(input.value || '').trim();
  const variantName = String(input.variantName || '').trim();

  if (!attribute || attribute.length > 40) return { error: 'Invalid' };
  if (!value || value.length > 120) return { error: 'Invalid' };
  if (!variantName || variantName.length > 40) return { error: 'Invalid' };
  if (!Number.isInteger(priority) || priority < 0 || priority > 1000) return { error: 'Invalid' };

  const flag = await io.fetch('Flag', flagId);
  if (!flag) return { error: 'NotFound' };
  if (flag.ownerId !== actor.id) return { error: 'Forbidden' };

  const variants = await io.find('Variant', { where: { flagId }, limit: 20 });
  const known = (variants.items || []).some((row) => row.name === variantName);
  if (!known) return { error: 'Invalid' };

  const rule = {
    id: await io.new(),
    flagId,
    priority,
    attribute,
    value,
    variantName,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Rule', rule);
  return { result: rule };
}
