// The durable experiment, not the live tally: the summary is the Python
// service's route, so the control plane has one source for each fact.
export async function experiment(input, io) {
  const actor = await io.actor();
  const experimentId = String(input.experimentId || '');
  const row = await io.fetch('Experiment', experimentId);
  if (!row) return { error: 'NotFound' };
  const flag = await io.fetch('Flag', row.flagId);
  if (!flag || flag.ownerId !== actor.id) return { error: 'Forbidden' };

  const variants = await io.find('Variant', { where: { flagId: row.flagId }, order: 'weight desc', limit: 20 });
  return { result: { experiment: row, variants: variants.items || [] } };
}
