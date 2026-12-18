export async function dead(input, io) {
  const items = await io.queueDead('deliveries');
  const ids = items.map((item) => (item && item.payload ? String(item.payload) : ''));
  const errors = items.map((item) => (item ? String(item.lastError || '') : ''));
  return { result: { topic: 'deliveries', total: items.length, ids, errors } };
}
