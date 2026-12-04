// One SDK flush. The event ids are claimed in Redis for 24h (the kv ttl),
// the accepted events become one NDJSON object in S3, and the queue message
// carries only the batch id and the key. The normalizer never sees a payload
// in the broker.
const MAX_EVENTS = 200;

function ndjson(event, tenantId, batchId) {
  return JSON.stringify({
    tenantId,
    batchId,
    eventId: event.eventId,
    name: event.name,
    actorId: event.actorId,
    url: event.url,
    userAgent: event.userAgent,
    occurredAt: event.occurredAt,
    value: Number(event.value || 0),
  });
}

export async function collect(input, io) {
  const apiKey = String(input.apiKey || '').trim();
  const events = Array.isArray(input.events) ? input.events : [];
  if (!apiKey || events.length === 0) return { error: 'Invalid' };
  if (events.length > MAX_EVENTS) return { error: 'Invalid' };

  const page = await io.find('Tenant', { where: { apiKey }, limit: 1 });
  const tenant = (page.items || [])[0];
  if (!tenant) return { error: 'NotFound' };

  const batchId = await io.new();
  const now = new Date().toISOString();
  const day = now.slice(0, 10);
  const rawKey = 'raw/' + tenant.id + '/' + day + '/' + batchId + '.ndjson';
  const inBatch = new Set();
  const accepted = [];
  let duplicates = 0;
  let rejected = 0;

  for (const event of events) {
    const eventId = String(event.eventId || '').trim();
    const name = String(event.name || '').trim().toLowerCase();
    const occurredAt = String(event.occurredAt || '').trim();
    if (!eventId || !name || !occurredAt) {
      rejected += 1;
      continue;
    }
    if (inBatch.has(eventId)) {
      duplicates += 1;
      continue;
    }
    const marker = 'seen:' + tenant.id + ':' + eventId;
    if (await io.has(marker)) {
      duplicates += 1;
      continue;
    }
    inBatch.add(eventId);
    await io.set(marker, '1');
    accepted.push({ eventId, name, actorId: String(event.actorId || ''), url: String(event.url || ''), userAgent: String(event.userAgent || ''), occurredAt, value: Number(event.value || 0) });
  }

  if (accepted.length === 0) {
    return { result: { batchId: '', accepted: 0, duplicates, queued: false } };
  }

  await io.blobPut(rawKey, accepted.map((event) => ndjson(event, tenant.id, batchId)).join(String.fromCharCode(10)) + String.fromCharCode(10), 'application/x-ndjson');
  await io.insert('EventBatch', {
    id: batchId,
    tenantId: tenant.id,
    rawKey,
    cleanKey: '',
    received: events.length,
    accepted: accepted.length,
    duplicates,
    rejected,
    phase: 'received',
    createdAt: now,
  });
  await io.update('Tenant', tenant.id, {
    eventCount: Number(tenant.eventCount || 0) + accepted.length,
    lastBatchId: batchId,
  });
  await io.queuePublish('events_raw', {
    batchId,
    tenantId: tenant.id,
    rawKey,
    accepted: accepted.length,
  });
  return { result: { batchId, accepted: accepted.length, duplicates, queued: true } };
}
