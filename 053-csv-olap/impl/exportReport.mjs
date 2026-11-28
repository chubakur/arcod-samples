// The export is the same aggregate, written once as a CSV row set: the artifact
// is the bytes in S3, not a second source of truth. The key is derived from the
// upload, so a repeated export overwrites.
export async function exportReport(input, io) {
  const num = (value) => {
    const n = Number(value);
    return Number.isFinite(n) ? n : 0;
  };
  const id = String(input.id || '');
  const upload = await io.fetch('Upload', id);
  if (!upload) return { error: 'NotFound' };

  const rows = await io.olapSelect('OrderEvent', {
    where: { uploadId: id },
    groupBy: ['region'],
    metrics: [
      { name: 'orders', op: 'count', field: 'orderId', distinct: true },
      { name: 'revenue', op: 'sum', field: 'amount' },
    ],
    order: 'region asc',
    limit: 100,
  });

  const header = 'region,orders,revenue';
  const lines = rows.map((row) => [
    String(row.region).replace(/,/g, ' '),
    num(row.orders),
    num(row.revenue),
  ].join(','));
  const key = 'reports/' + id + '.csv';
  await io.blobPut(key, [header].concat(lines).join('\n') + '\n', 'text/csv; charset=utf-8');
  return { result: { key, rows: lines.length } };
}
