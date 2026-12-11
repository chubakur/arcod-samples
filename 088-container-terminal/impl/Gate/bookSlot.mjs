// One gate window for one box: (day, hour, gate) is unique, so two truckers
// cannot take the same window.
export async function bookSlot(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const containerId = String(input.containerId || '');
  const day = String(input.day || '').trim();
  const hour = Number(input.hour);
  const gate = String(input.gate || '').trim();
  const truckPlate = String(input.truckPlate || '').trim().toUpperCase();

  const container = await io.fetch('Container', containerId);
  if (!container) return { error: 'NotFound' };
  if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(day)) return { error: 'Invalid' };
  if (!Number.isInteger(hour) || hour < 0 || hour > 23) return { error: 'Invalid' };
  if (gate !== 'north' && gate !== 'south') return { error: 'Invalid' };
  if (!truckPlate) return { error: 'Invalid' };
  if (String(container.state) !== 'registered') return { error: 'Conflict' };

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Slot', { id, containerId, day, hour, gate, truckPlate, state: 'booked', createdAt: now });
  return {
    result: { id, containerId, day, hour, gate, truckPlate, state: 'booked', createdAt: now },
  };
}
