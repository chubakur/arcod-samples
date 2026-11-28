// The smoke helper that proves at-least-once: re-publish the same upload.
export async function reingest(input, io) {
  const id = String(input.id || '');
  const upload = await io.fetch('Upload', id);
  if (!upload) return { error: 'NotFound' };
  const updated = await io.update('Upload', id, { status: 'queued', doneAt: null });
  await io.queuePublish('ingest', id);
  return { result: updated };
}
