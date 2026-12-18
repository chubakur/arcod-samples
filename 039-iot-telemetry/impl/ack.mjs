// Ack is a conditional transition: only an open alert can move to acked, so a
// concurrent resolve stops it instead of being overwritten.
export async function ack(input, io) {
  const id = String(input.id || '');
  if (!id) return { error: 'NotFound' };
  const patch = { status: 'acked', ackedAt: new Date().toISOString() };
  const moved = await io.updateWhere('Alert', { id, status: 'open' }, patch);
  if (moved && Number(moved.updated) > 0) return { result: moved.record };

  const alert = await io.fetch('Alert', id);
  if (!alert) return { error: 'NotFound' };
  if (alert.status === 'resolved') return { error: 'Conflict' };
  return { result: alert };
}
