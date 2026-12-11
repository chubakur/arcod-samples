// The truck is at the gate: the window closes, the box moves to gate_in and
// Go is asked to place it. A repeat is a conflict, not a second move.
export async function arrive(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const slotId = String(input.slotId || '');
  const slot = await io.fetch('Slot', slotId);
  if (!slot) return { error: 'NotFound' };
  if (String(slot.state) !== 'booked') return { error: 'Conflict' };
  const container = await io.fetch('Container', String(slot.containerId));
  if (!container) return { error: 'NotFound' };
  if (String(container.state) !== 'registered') return { error: 'Conflict' };

  await io.update('Slot', slotId, { state: 'gate_in' });
  await io.update('Container', String(container.id), { state: 'gate_in' });
  await io.queuePublish('gate_in', {
    containerId: String(container.id),
    slotId,
    size: Number(container.size),
    weightKg: Number(container.weightKg),
    gate: String(slot.gate),
  });
  return { result: { slotId, state: 'gate_in' } };
}
