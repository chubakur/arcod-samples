// The agent confirms the setpoint. A key of another site cannot ack the
// command: the row belongs to one meter.
export async function ackCommand(input, io) {
  const req = request();
  const key = String((req && req.headers && req.headers['x-site-key']) || '').trim();
  if (!key) return { error: 'Unauthorized' };
  const commandId = String(input.commandId || '');
  const command = await io.fetch('Command', commandId);
  if (!command) return { error: 'NotFound' };
  const site = await io.fetch('Site', String(command.siteId));
  if (!site) return { error: 'NotFound' };
  const digest = await io.digest('sha256', key);
  if (digest !== String(site.keyHash)) return { error: 'NotFound' };
  if (String(command.phase) !== 'issued') return { error: 'Conflict' };
  const note = String(input.note || '').slice(0, 200);
  const now = new Date().toISOString();
  await io.update('Command', commandId, { phase: 'acked', note, ackedAt: now });
  await io.publish('board', {
    kind: 'ack',
    refId: commandId,
    detail: String(site.code) + ' acked ' + String(command.targetKw) + ' kW',
    occurredAt: now,
  });
  return {
    result: {
      id: commandId,
      siteId: String(command.siteId),
      targetKw: Number(command.targetKw || 0),
      minutes: Number(command.minutes || 0),
      phase: 'acked',
      note,
      createdAt: String(command.createdAt || ''),
      ackedAt: now,
    },
  };
}
