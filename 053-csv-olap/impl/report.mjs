// ClickHouse answers 64-bit integers as strings in FORMAT JSON, so every
// metric goes through Number before it reaches the typed shape.
export async function report(input, io) {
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

  const regions = rows.map((row) => ({
    region: String(row.region),
    orders: num(row.orders),
    revenue: num(row.revenue),
  }));
  return {
    result: {
      uploadId: id,
      regions: regions.length,
      orders: regions.reduce((sum, row) => sum + row.orders, 0),
      revenue: regions.reduce((sum, row) => sum + row.revenue, 0),
      rows: regions,
    },
  };
}
