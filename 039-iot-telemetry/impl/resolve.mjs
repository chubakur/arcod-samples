export async function resolve(input, io) {
  const id = String(input.id || '');
  if (!id) return { error: 'NotFound' };
  const patch = { status: 'resolved', resolvedAt: new Date().toISOString() };
  const moved = await io.updateWhere('Alert', { id, status: { in: ['open', 'acked'] } }, patch);
  if (moved && Number(moved.updated) > 0) return { result: moved.record };

  const alert = await io.fetch('Alert', id);
  if (!alert) return { error: 'NotFound' };
  if (alert.status === 'resolved') return { error: 'Conflict' };
  return { result: alert };
}
