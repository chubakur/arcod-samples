export async function rebuildOee(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const period = String(input.period || '').trim();
  if (!/^\d{4}-\d{2}$/.test(period)) return { error: 'Invalid' };
  await io.queuePublish('oee_requested', { period, at: new Date().toISOString() });
  return { result: { accepted: true, topic: 'oee_requested' } };
}
