// The clean NDJSON is in S3; the broker carried a pointer. Each line becomes
// one ClickHouse row, then the batch row moves to loaded and the digest job is
// published. A retry appends the same rows again — the report asks for
// distinct actors, so a duplicate row cannot invent a second person.
export async function load(input, io) {
  const batchId = String(input.batchId || '');
  const tenantId = String(input.tenantId || '');
  const cleanKey = String(input.cleanKey || '');
  if (!batchId || !cleanKey) return { result: { loaded: 0, skipped: true } };

  const text = await io.blobGet(cleanKey);
  const lines = String(text || '').split(String.fromCharCode(10)).filter((line) => line.trim() !== '');
  let loaded = 0;
  for (const line of lines) {
    let event;
    try {
      event = JSON.parse(line);
    } catch (error) {
      continue;
    }
    await io.olapAppend('Event', {
      id: tenantId + ':' + batchId + ':' + String(event.eventId || loaded),
      tenantId,
      batchId,
      eventId: String(event.eventId || ''),
      name: String(event.name || ''),
      actorId: String(event.actorId || ''),
      source: String(event.source || ''),
      path: String(event.path || ''),
      isBot: Boolean(event.isBot),
      value: Number(event.value || 0),
      occurredAt: String(event.occurredAt || new Date().toISOString()),
    });
    loaded += 1;
  }

  const row = await io.fetch('EventBatch', batchId);
  const now = new Date().toISOString();
  if (row) {
    await io.update('EventBatch', batchId, {
      phase: 'loaded',
      cleanKey,
      accepted: Number(input.accepted || loaded),
      rejected: Number(row.rejected || 0) + Number(input.rejected || 0),
      loadedAt: now,
    });
  }
  await io.queuePublish('batch_loaded', {
    batchId,
    tenantId,
    rawKey: row ? String(row.rawKey || '') : '',
    cleanKey,
    accepted: Number(input.accepted || loaded),
    rejected: Number(input.rejected || 0),
    at: now,
  });
  return { result: { loaded } };
}
