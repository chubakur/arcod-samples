// Dead letters across the three topics. A non-empty list means a consumer
// spent its retries; the smoke run requires an empty list.
export async function dead(input, io) {
  const rows = [];
  for (const topic of ['imports', 'segmented', 'bundles']) {
    const items = await io.queueDead(topic);
    for (const item of items || []) {
      const payload = item && item.payload ? item.payload : {};
      const label = payload.importId || payload.bundleId || payload.projectId || payload;
      rows.push(topic + ' ' + String(label) + ' :: ' + String((item && item.lastError) || 'unknown'));
    }
  }
  return { result: rows };
}
