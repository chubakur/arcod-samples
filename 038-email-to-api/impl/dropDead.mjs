export async function dropDead(input, io) {
  const text = String(input.payload || '');
  if (!text) return { result: { dropped: false } };

  let payload = text;
  try {
    const parsed = JSON.parse(text);
    payload = parsed && typeof parsed === 'object' && parsed.payload !== undefined ? parsed.payload : parsed;
  } catch {
    payload = text;
  }
  const dropped = await io.queueDeadDrop('deliver', payload);
  return { result: { dropped: Boolean(dropped) } };
}
