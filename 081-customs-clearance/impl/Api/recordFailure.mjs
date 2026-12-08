export async function recordFailure(input, io) {
  const id = await io.new();
  await io.insert('Failure', {
    id,
    step: String(input.step || ''),
    error: String(input.error || '').slice(0, 500),
  });
  return { result: { id, step: String(input.step || ''), error: String(input.error || '').slice(0, 500) } };
}
