// The public view hides the operator's identity and the row timestamps: a
// driver needs the connector, the price and whether it is free.
export async function stations(input, io) {
  const page = await io.find('Station', { order: 'name asc', limit: 100 });
  const rows = (page && page.items) || [];
  const items = rows.map((row) => ({
    id: String(row.id || ''),
    name: String(row.name || ''),
    address: String(row.address || ''),
    powerKw: Number(row.powerKw || 0),
    priceCentsPerKwh: Number(row.priceCentsPerKwh || 0),
    connector: String(row.connector || ''),
    status: String(row.status || ''),
  }));
  const total = await io.count('Station', {});
  return { result: { items, total } };
}
