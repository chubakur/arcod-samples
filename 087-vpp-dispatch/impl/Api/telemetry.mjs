// The meter pushes a reading. A site authenticates with a key, not a realm
// token: the digest is compared with the row, and the key itself is never
// stored. The last reading of a window closes it in Go.
export async function telemetry(input, io) {
  const req = request();
  const key = String((req && req.headers && req.headers['x-site-key']) || '').trim();
  const windowId = String(input.windowId || '');
  if (!key) return { error: 'Unauthorized' };
  const window = await io.fetch('Window', windowId);
  if (!window) return { error: 'NotFound' };
  const site = await io.fetch('Site', String(window.siteId));
  if (!site) return { error: 'NotFound' };
  const digest = await io.digest('sha256', key);
  if (digest !== String(site.keyHash)) return { error: 'Unauthorized' };
  if (String(window.state) !== 'open') return { error: 'Conflict' };
  const wh = Number(input.wh);
  const capacityWh = Number(site.capacityKw || 0) * 1000;
  if (!Number.isInteger(wh) || wh < 0 || wh > capacityWh * 2) return { error: 'Invalid' };
  await io.queuePublish('telemetry', {
    readingId: String(await io.new()),
    windowId,
    siteId: String(window.siteId),
    hour: Number(window.hour || 0),
    wh,
    last: Boolean(input.last),
    occurredAt: new Date().toISOString(),
  });
  return { result: { windowId, accepted: true } };
}
