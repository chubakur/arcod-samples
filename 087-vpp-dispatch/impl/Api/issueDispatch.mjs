// A setpoint leaves for the site agent through the queue. The board hears it
// live, and a delayed message expires the command if the agent never acks.
export async function issueDispatch(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const siteId = String(input.siteId || '');
  const targetKw = Number(input.targetKw);
  const minutes = Number(input.minutes);
  if (!Number.isInteger(targetKw) || Math.abs(targetKw) > 100000) return { error: 'Invalid' };
  if (!Number.isInteger(minutes) || minutes < 1 || minutes > 1440) return { error: 'Invalid' };
  const site = await io.fetch('Site', siteId);
  if (!site) return { error: 'NotFound' };
  if (String(site.state) !== 'active') return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Command', {
    id,
    siteId,
    targetKw,
    minutes,
    phase: 'issued',
    note: '',
    createdAt: now,
    ackedAt: null,
  });
  await io.publish('dispatch', {
    commandId: id,
    siteId,
    targetKw,
    minutes,
    occurredAt: now,
  });
  // Four seconds is the demo guard; a real fleet would use minutes * 60.
  await io.queuePublishLater('command_timeout', { commandId: id, occurredAt: now }, 4);
  await io.publish('board', {
    kind: 'dispatch',
    refId: id,
    detail: String(site.code) + ' setpoint ' + targetKw + ' kW',
    occurredAt: now,
  });
  return { result: { id, phase: 'issued' } };
}
