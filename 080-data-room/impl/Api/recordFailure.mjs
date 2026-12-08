export async function recordFailure(input, io) {
  const step = String(input.step || '');
  const error = String(input.error || '');
  if (!step) return { error: 'Invalid' };
  const id = await io.new();
  await io.insert('Failure', { id, step, error });
  return { result: { id, step, error } };
}
