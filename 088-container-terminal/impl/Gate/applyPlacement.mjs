// Go placed the box: the row remembers the block and the crane, and the gate
// window is done. A repeat writes the same values.
export async function applyPlacement(input, io) {
  const containerId = String(input.containerId || '');
  const row = await io.fetch('Container', containerId);
  if (!row) return { ok: false, reason: 'container_missing' };
  await io.update('Container', containerId, {
    block: String(input.block || ''),
    crane: String(input.crane || ''),
    state: 'yard',
  });
  const slotId = String(input.slotId || '');
  if (slotId) {
    const slot = await io.fetch('Slot', slotId);
    if (slot) await io.update('Slot', slotId, { state: 'done' });
  }
  return { ok: true };
}
