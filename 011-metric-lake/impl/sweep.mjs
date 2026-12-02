export async function sweep(input, io) {
  const horizonHours = Number(input.horizonHours == null ? 24 : input.horizonHours);
  if (!Number.isInteger(horizonHours) || horizonHours < 1 || horizonHours > 24 * 365) {
    return { error: 'Invalid' };
  }

  const at = Date.now();
  const cutoff = new Date(at - horizonHours * 3600 * 1000).toISOString();

  // ClickHouse owns raw retention: the TTL drops the rows. Sweep reports how
  // many are already past the horizon and removes the control rows that point
  // at them, so the count below is "seen", not "deleted from OLAP".
  const old = await io.olapSelect('SampleEvent', {
    where: { ts: { lt: cutoff } },
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const points = Number((old[0] && old[0].n) || 0);

  let batches = 0;
  for (let round = 0; round < 40; round += 1) {
    const page = await io.find('Batch', { where: { last: { lt: cutoff } }, limit: 500 });
    const items = page.items || [];
    if (items.length === 0) break;
    for (const item of items) {
      const gone = await io.remove('Batch', item.id);
      if (gone !== false) batches += 1;
    }
    if (items.length < 500) break;
  }

  const stamp = new Date(at).toISOString();
  const report = 'retention/' + stamp.replace(/[:.]/g, '-') + '.json';
  const payload = JSON.stringify({ cutoff, horizonHours, points, batches, at: stamp });
  await io.blobPut(report, payload, 'application/json');

  return { result: { horizonHours, cutoff, points, batches, report, at: stamp } };
}
