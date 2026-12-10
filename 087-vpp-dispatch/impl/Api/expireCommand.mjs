// The delayed guard. An acked command is left alone; an issued one expires.
export async function expireCommand(input, io) {
  const commandId = String(input.commandId || '');
  const row = await io.fetch('Command', commandId);
  if (!row) return { ok: false, reason: 'command_missing' };
  if (String(row.phase) !== 'issued') return { ok: false, skipped: true };
  const now = new Date().toISOString();
  await io.update('Command', commandId, { phase: 'expired' });
  await io.publish('board', {
    kind: 'expired',
    refId: commandId,
    detail: 'command expired without ack',
    occurredAt: now,
  });
  return { ok: true };
}
