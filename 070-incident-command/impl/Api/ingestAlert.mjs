// The webhook: a monitoring system holds a per-service token, not a Keycloak
// session. Only the scrypt record is in Postgres; the token itself is never
// stored. The alert is published, not written: the Go valve decides what
// reaches the ledger.
async function ingestFingerprint(serviceId, rule, source) {
  const text = serviceId + '|' + rule + '|' + source;
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest)).slice(0, 8)
    .map((b) => b.toString(16).padStart(2, '0')).join('');
}

export async function ingestAlert(input, io) {
  const slug = String(input.serviceSlug || '').trim().toLowerCase();
  const token = String(input.token || '').trim();
  const rule = String(input.rule || '').trim();
  const severity = String(input.severity || 'SEV3').trim().toUpperCase();
  const source = String(input.source || '').trim();
  const detail = String(input.detail || '').trim();
  if (!slug || !token || !rule) return { error: 'Invalid' };

  const found = await io.remote('LedgerApi', 'serviceBySlug', { slug });
  if (found.status === 404 || !found.body) return { error: 'NotFound' };
  const service = found.body;
  if (!(await io.verify(token, String(service.tokenHash || '')))) return { error: 'Forbidden' };

  // Load shedding, not a quota: one counter per service per minute. A minute
  // that nobody hits leaves one idle key, which is cheaper than a TTL sweep.
  const minute = Math.floor(Date.now() / 60000);
  const seen = await io.counter('alerts:' + service.id + ':' + minute, 1);
  if (Number(seen) > 120) return { error: 'Unavailable' };

  const alertId = await io.new();
  const fingerprint = await ingestFingerprint(String(service.id), rule, source);
  await io.queuePublish('alerts_raw', {
    alertId,
    serviceId: service.id,
    fingerprint,
    title: rule,
    severity,
    rule,
    source,
    detail,
  });
  return { result: { accepted: true, alertId, fingerprint } };
}
