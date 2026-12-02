// One publish writes one Redis string. The Go edge never asks Postgres: the
// snapshot carries the version, the salt, the weighted variants, the ordered
// rules and the running experiment id, so an evaluation is one GET.
export async function publish(input, io) {
  const actor = await io.actor();
  const flagId = String(input.flagId || '');
  const flag = await io.fetch('Flag', flagId);
  if (!flag) return { error: 'NotFound' };
  if (flag.ownerId !== actor.id) return { error: 'Forbidden' };

  const variants = await io.find('Variant', { where: { flagId }, order: 'weight desc', limit: 20 });
  const rows = variants.items || [];
  if (rows.length < 2) return { error: 'Invalid' };
  const total = rows.reduce((sum, row) => sum + Number(row.weight || 0), 0);
  if (total !== 100) return { error: 'Invalid' };

  const rules = await io.find('Rule', { where: { flagId }, order: 'priority asc', limit: 50 });
  const ruleRows = rules.items || [];
  const names = new Set(rows.map((row) => row.name));
  for (const rule of ruleRows) {
    if (!names.has(rule.variantName)) return { error: 'Invalid' };
  }

  const running = await io.find('Experiment', { where: { flagId, state: 'running' }, limit: 1 });
  const experimentId = ((running.items || [])[0] || {}).id || '';

  const now = new Date().toISOString();
  const version = Number(flag.version || 0) + 1;
  await io.update('Flag', flagId, { state: 'live', version, updatedAt: now });

  const snapshot = {
    key: flag.key,
    version,
    rollout: Number(flag.rollout || 0),
    salt: flag.salt,
    experimentId,
    variants: rows.map((row) => ({ name: row.name, weight: Number(row.weight), control: row.control === true })),
    rules: ruleRows.map((row) => ({ priority: Number(row.priority), attribute: row.attribute, value: row.value, variant: row.variantName })),
  };
  await io.set('flag:' + flag.key, JSON.stringify(snapshot));

  const updated = await io.fetch('Flag', flagId);
  return { result: { flag: updated, variants: rows, rules: ruleRows } };
}
