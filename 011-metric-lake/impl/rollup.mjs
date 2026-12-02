export async function rollup(input, io) {
  // The runtime hands a single-parameter job { batchId }; accept a bare id too.
  const id = String(typeof input === 'string' ? input : (input && input.batchId) || '');
  if (!id) return { result: false };

  const batch = await io.fetch('Batch', id);
  if (!batch) return { result: false };
  if (batch.status === 'rolled') return { result: true };

  // The column store already has the rows; ask it for one row per minute,
  // then check the monitor against the peak. No Bucket table is folded here.
  const rows = await io.olapSelect('SampleEvent', {
    where: { batchId: id },
    groupBy: ['slot'],
    metrics: [
      { name: 'cnt', op: 'count', field: 'id' },
      { name: 'hi', op: 'max', field: 'value' },
    ],
    order: 'slot asc',
    limit: 1000,
  });

  if (rows.length === 0) {
    // The delayed message should have outrun the insert; if it did not, let
    // the queue retry instead of marking the batch rolled with no alert.
    throw new Error('SampleEvent rows are not visible yet for batch ' + id);
  }

  const metric = String(batch.metric);
  let peak = null;
  let total = 0;
  for (const row of rows) {
    const hi = Number(row.hi);
    total += Number(row.cnt || 0);
    if (!peak || hi > peak.hi) peak = { slot: String(row.slot), hi };
  }

  await io.update('Batch', id, { status: 'rolled' });

  const monitor = await io.find('Monitor', { where: { metric }, limit: 1 });
  const watched = (monitor.items || [])[0];
  if (watched && peak && peak.hi > Number(watched.threshold)) {
    const alert = {
      id: await io.new(),
      metric,
      slot: peak.slot,
      hi: peak.hi,
      threshold: Number(watched.threshold),
      sentAt: new Date().toISOString(),
    };
    await io.insert('Alert', alert);
    try {
      await io.remote('Alerter', 'notify', alert);
    } catch (err) {
      // The alert stays in the table; a delivery retry is the operator's call.
    }
  }

  return { result: { batchId: id, points: total } };
}
