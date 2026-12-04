// The Go worker has already validated and hashed the object. This body only
// records the verdict on the media row.
export async function finalizeMedia(input, io) {
  const mediaId = String(input.mediaId || '');
  const row = await io.fetch('Media', mediaId);
  if (!row) return { result: { stored: false } };
  const accepted = Boolean(input.accepted);
  await io.update('Media', mediaId, {
    phase: accepted ? 'ready' : 'rejected',
    sha256: String(input.hash || ''),
    width: Number(input.width || 0),
    height: Number(input.height || 0),
  });
  return { result: { stored: true, phase: accepted ? 'ready' : 'rejected' } };
}
