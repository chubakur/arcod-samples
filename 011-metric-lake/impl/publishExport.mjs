export async function publishExport(input, io) {
  const metric = String(input.metric || '').trim();
  if (!metric) return { error: 'Invalid' };
  const fromMs = Date.parse(String(input.from || ''));
  const toMs = Date.parse(String(input.to || ''));
  if (!Number.isFinite(fromMs) || !Number.isFinite(toMs) || toMs <= fromMs) {
    return { error: 'Invalid' };
  }

  const rows = await io.olapSelect('SampleEvent', {
    where: {
      metric,
      ts: { gte: new Date(fromMs).toISOString(), lte: new Date(toMs).toISOString() },
    },
    groupBy: ['slot'],
    metrics: [
      { name: 'cnt', op: 'count', field: 'id' },
      { name: 'total', op: 'sum', field: 'value' },
      { name: 'lo', op: 'min', field: 'value' },
      { name: 'hi', op: 'max', field: 'value' },
    ],
    order: 'slot asc',
    limit: 10000,
  });
  if (rows.length === 0) return { error: 'NotFound' };

  const out = rows.map((row) => {
    const cnt = Number(row.cnt || 0);
    const total = Number(row.total || 0);
    return {
      slot: String(row.slot),
      cnt,
      total,
      lo: Number(row.lo),
      hi: Number(row.hi),
      mean: cnt === 0 ? 0 : Math.round((total / cnt) * 1e6) / 1e6,
    };
  });

  const body = out.map((row) => JSON.stringify(row)).join('\n') + '\n';
  const id = await io.new();
  const objectKey = 'exports/' + metric + '/' + id + '.jsonl';
  await io.blobPut(objectKey, body, 'application/x-ndjson');

  const rec = {
    id,
    metric,
    from: new Date(fromMs).toISOString(),
    to: new Date(toMs).toISOString(),
    objectKey,
    lines: out.length,
    bytes: Buffer.byteLength(body, 'utf8'),
    createdAt: new Date().toISOString(),
  };
  await io.insert('ExportRec', rec);
  return { result: rec };
}
