export async function dead(input, io) {
  const topics = ['fingerprints', 'accepted'];
  const all = [];
  for (const topic of topics) {
    const rows = await io.queueDead(topic);
    for (const row of rows || []) all.push(JSON.stringify(row));
  }
  return { result: all };
}
