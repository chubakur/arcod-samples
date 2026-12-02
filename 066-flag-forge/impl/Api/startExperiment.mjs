// The experiment is a durable row plus one Redis key the Python tally reads.
// The snapshot is patched in place with the new experiment id: the next edge
// evaluation starts publishing exposures, and a later publish recomputes it.
export async function startExperiment(input, io) {
  const actor = await io.actor();
  const flagId = String(input.flagId || '');
  const name = String(input.name || '').trim();
  const metric = String(input.metric || '').trim();
  const minExposures = Number(input.minExposures);

  if (!name || name.length > 120) return { error: 'Invalid' };
  if (!metric || metric.length > 60) return { error: 'Invalid' };
  if (!Number.isInteger(minExposures) || minExposures < 1 || minExposures > 1000000) return { error: 'Invalid' };

  const flag = await io.fetch('Flag', flagId);
  if (!flag) return { error: 'NotFound' };
  if (flag.ownerId !== actor.id) return { error: 'Forbidden' };
  if (flag.state !== 'live') return { error: 'Conflict' };

  const running = await io.find('Experiment', { where: { flagId, state: 'running' }, limit: 1 });
  if ((running.items || []).length > 0) return { error: 'Conflict' };

  const variants = await io.find('Variant', { where: { flagId }, order: 'weight desc', limit: 20 });
  const rows = variants.items || [];
  if (rows.length < 2) return { error: 'Conflict' };

  const id = await io.new();
  const experiment = {
    id,
    flagId,
    flagKey: flag.key,
    name,
    metric,
    ownerEmail: flag.ownerEmail,
    state: 'running',
    minExposures,
    winner: '',
    reportKey: '',
    startedAt: new Date().toISOString(),
    concludedAt: null,
  };
  await io.insert('Experiment', experiment);

  const ordered = rows.slice().sort((left, right) => {
    if (left.control === right.control) return String(left.name).localeCompare(String(right.name));
    return left.control === true ? -1 : 1;
  });
  await io.set('exp:' + id + ':variants', ordered.map((row) => row.name).join('|'));

  const snapshotText = await io.get('flag:' + flag.key);
  if (typeof snapshotText === 'string' && snapshotText) {
    try {
      const snapshot = JSON.parse(snapshotText);
      snapshot.experimentId = id;
      await io.set('flag:' + flag.key, JSON.stringify(snapshot));
    } catch (error) {
      // A corrupt snapshot is fixed by the next publish; the experiment row
      // is already valid and the stats key is written.
    }
  }

  return { result: experiment };
}
