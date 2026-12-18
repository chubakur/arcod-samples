export async function ingest(input, io) {
  const source = String(input.source || '').trim();
  const key = String(input.key || '').trim();
  const eventType = String(input.eventType || '').trim();
  const payload = String(input.payload == null ? '' : input.payload);
  const failFirst = input.failFirst == null ? 0 : Number(input.failFirst);

  if (source.length < 1 || source.length > 64) return { error: 'Invalid' };
  if (key.length < 1 || key.length > 200) return { error: 'Invalid' };
  if (eventType.length < 1 || eventType.length > 100) return { error: 'Invalid' };
  if (payload.length > 65536) return { error: 'Invalid' };
  if (!Number.isInteger(failFirst) || failFirst < 0 || failFirst > 10) return { error: 'Invalid' };

  // Idempotency: the composite unique key (source, key) is the sender's stable
  // event id; the insert itself is the atomic arbiter, so two concurrent
  // deliveries of the same hook produce one event and one duplicate.
  const existing = await io.find('Event', { where: { source, key }, limit: 1 });
  if ((existing.items || []).length > 0) {
    return { result: { event: existing.items[0], duplicate: true } };
  }

  const id = await io.new();
  const event = {
    id,
    source,
    key,
    eventType,
    payload,
    status: 'pending',
    attempts: 0,
    failFirst,
    receivedAt: new Date().toISOString(),
    deliveredAt: null,
  };

  try {
    await io.insert('Event', event);
  } catch (error) {
    const code = error && (error.error || error.name);
    if (code === 'Conflict') {
      const raced = await io.find('Event', { where: { source, key }, limit: 1 });
      const foundRow = (raced.items || [])[0];
      if (foundRow) return { result: { event: foundRow, duplicate: true } };
    }
    throw error;
  }
  await io.queuePublish('deliveries', id);

  return { result: { event, duplicate: false } };
}
