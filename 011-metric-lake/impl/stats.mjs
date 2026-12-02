export async function stats(input, io) {
  const metric = String(input.metric || '').trim();
  if (!metric) return { error: 'NotFound' };

  const rows = await io.olapSelect('SampleEvent', {
    where: { metric },
    metrics: [
      { name: 'cnt', op: 'count', field: 'id' },
      { name: 'total', op: 'sum', field: 'value' },
      { name: 'lo', op: 'min', field: 'value' },
      { name: 'hi', op: 'max', field: 'value' },
      { name: 'from', op: 'min', field: 'slot' },
      { name: 'to', op: 'max', field: 'slot' },
    ],
  });
  const row = rows[0];
  if (!row || Number(row.cnt) === 0) return { error: 'NotFound' };

  const cnt = Number(row.cnt);
  const total = Number(row.total);
  const from = String(row.from);
  const to = String(row.to);
  const hour = Math.floor(Date.parse(from) / 3600000) * 3600000;
  return {
    result: {
      metric,
      from,
      to,
      step: 3600,
      points: [
        {
          slot: new Date(hour).toISOString(),
          cnt,
          total: Math.round(total * 1e6) / 1e6,
          lo: Number(row.lo),
          hi: Number(row.hi),
          mean: cnt === 0 ? 0 : Math.round((total / cnt) * 1e6) / 1e6,
        },
      ],
      missing: 0,
      total: cnt,
    },
  };
}
