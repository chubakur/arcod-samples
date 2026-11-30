// The SQL row plus the two redis records other runtimes wrote. A record that
// is not there yet stays null instead of a guessed default.
export async function getSample(input, io) {
  const id = String(input.id || '');
  const sample = id ? await io.fetch('Sample', id) : null;
  if (!sample) return { error: 'NotFound' };
  const analysis = await io.get('analysis:' + id);
  const invoice = await io.get('invoice:' + id);
  return { result: { sample, analysis: analysis || null, invoice: invoice || null } };
}
