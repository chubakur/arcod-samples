// A run binds a work order to one machine and one shift. The work order must
// exist and the machine must be active; the run owns the counters from here.
export async function startRun(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const workOrderId = String(input.workOrderId || '');
  const machineId = String(input.machineId || '');
  const shift = String(input.shift || '').trim().toUpperCase();
  const plannedSeconds = Number(input.plannedSeconds);
  if (!workOrderId || !machineId || !/^[A-Z0-9-]{1,12}$/.test(shift)) return { error: 'Invalid' };
  if (!Number.isInteger(plannedSeconds) || plannedSeconds < 60 || plannedSeconds > 604800) return { error: 'Invalid' };

  const order = await io.fetch('WorkOrder', workOrderId);
  if (!order) return { error: 'NotFound' };
  const machine = await io.fetch('Machine', machineId);
  if (!machine || machine.phase !== 'active') return { error: 'NotFound' };

  const now = new Date().toISOString();
  const id = await io.new();
  await io.insert('Run', {
    id,
    workOrderId,
    machineId,
    shift,
    phase: 'running',
    goodQty: 0,
    scrapQty: 0,
    plannedSeconds,
    downtimeSeconds: 0,
    oeeLoaded: false,
    startedAt: now,
    endedAt: null,
    createdAt: now,
    updatedAt: now,
  });
  await io.update('WorkOrder', workOrderId, { phase: 'in_progress', updatedAt: now });
  return { result: { id, phase: 'running' } };
}
