export async function revokeKey(input, io) {
  const key = String(input.key || '').trim();
  if (key.length < 1) return { error: 'Invalid' };
  const record = await io.get('key:' + key);
  if (!record) return { error: 'NotFound' };
  await io.set('key:' + key, { ...record, active: false });
  return { result: true };
}
