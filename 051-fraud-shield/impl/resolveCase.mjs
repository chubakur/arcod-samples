// Conditional transition: only an open case can be resolved, so a racing
// reviewer loses instead of overwriting the first one's notes.
export async function resolveCase(input, io) {
  const body = input && typeof input === 'object' ? input : {};
  const caseId = String(body.caseId || '');
  const patch = {
    status: 'resolved',
    assignee: String(body.assignee || '').trim(),
    notes: String(body.notes || '').trim(),
    resolvedAt: new Date().toISOString(),
  };
  const moved = await io.updateWhere('Case', { id: caseId, status: 'open' }, patch);
  if (moved && Number(moved.updated) > 0) return { result: moved.record };

  const row = await io.fetch('Case', caseId);
  if (!row) return { error: 'NotFound' };
  return { error: 'Conflict' };
}
