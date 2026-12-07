// A machine is the unit of OEE: its ideal cycle time is what performance is
// measured against, so the number is validated here, not trusted later.
export async function createMachine(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const code = String(input.code || '').trim().toUpperCase();
  const name = String(input.name || '').trim();
  const line = String(input.line || '').trim();
  const idealCycleMs = Number(input.idealCycleMs);
  if (!/^[A-Z0-9-]{2,20}$/.test(code) || !name || !line) return { error: 'Invalid' };
  if (!Number.isInteger(idealCycleMs) || idealCycleMs < 100 || idealCycleMs > 3600000) return { error: 'Invalid' };

  const existing = await io.find('Machine', { where: { code }, limit: 1 });
  if ((existing.items || []).length > 0) return { error: 'Conflict' };

  const now = new Date().toISOString();
  const id = await io.new();
  await io.insert('Machine', {
    id,
    code,
    name,
    line,
    idealCycleMs,
    phase: 'active',
    createdAt: now,
  });
  return { result: { id, code, phase: 'active' } };
}
