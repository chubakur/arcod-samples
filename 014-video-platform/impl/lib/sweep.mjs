// A consumer that died mid-flight leaves a row in transcoding. Republishing the
// same idempotent message is safe: the consumer checks rendition rows first.
export async function runSweep(io) {
  const now = Date.now();
  const stale = await io.find('Video', { where: { status: 'transcoding' }, limit: 100 });
  let queued = 0;
  for (const item of stale.items || []) {
    const touched = Date.parse(item.updatedAt || item.createdAt || '');
    if (Number.isFinite(touched) && now - touched < 60000) continue;
    await io.update('Video', item.id, { status: 'queued', updatedAt: new Date(now).toISOString() });
    await io.queuePublish('transcode', { videoId: item.id });
    queued += 1;
  }
  return { ok: true, queued };
}
