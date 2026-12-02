// ClickHouse holds every raw event the archive consumer accepted. The count
// is read back by kind, which proves the queue -> Python -> Node -> OLAP
// chain without trusting any in-memory counter.
export async function telemetry(input, io) {
  const actor = await io.actor();
  const experimentId = String(input.experimentId || '');
  const row = await io.fetch('Experiment', experimentId);
  if (!row) return { error: 'NotFound' };
  const flag = await io.fetch('Flag', row.flagId);
  if (!flag || flag.ownerId !== actor.id) return { error: 'Forbidden' };

  const rows = await io.olapSelect('Telemetry', {
    where: { experimentId },
    groupBy: ['kind'],
    metrics: [{ name: 'total', op: 'count' }],
    order: 'kind asc',
    limit: 10,
  });
  let exposures = 0;
  let conversions = 0;
  for (const entry of rows) {
    const kind = String(entry.kind || '');
    const total = Number(entry.total || 0);
    if (kind === 'exposure') exposures += total;
    if (kind === 'conversion') conversions += total;
  }
  return { result: { experimentId, exposures, conversions, total: exposures + conversions } };
}
