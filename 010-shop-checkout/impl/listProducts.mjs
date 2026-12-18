export async function listProducts(input, io) {
  const raw = input.limit == null ? 50 : Number(input.limit);
  const limit = Number.isInteger(raw) && raw > 0 ? Math.min(200, raw) : 50;
  const cursor = input.cursor == null ? null : String(input.cursor);
  const page = await io.find('Product', { order: 'createdAt desc', limit, cursor });
  return { result: { items: page.items || [], next: page.next || null } };
}
