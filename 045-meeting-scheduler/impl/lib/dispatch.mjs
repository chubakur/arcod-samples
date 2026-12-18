// Claim due reminders atomically and queue one message per reminder. A racing
// dispatcher sees updated=0 for the row and does not publish a second message.
export async function runDispatch(io, nowMs) {
  const now = Number.isFinite(nowMs) ? nowMs : Date.now();
  const nowIso = new Date(now).toISOString();
  const pending = await io.find('Reminder', {
    where: { status: 'pending', dueAt: { lte: nowIso } },
    limit: 200,
  });
  let due = 0;
  let queued = 0;

  for (const reminder of pending.items || []) {
    due += 1;
    const moved = await io.updateWhere('Reminder', { id: reminder.id, status: 'pending' }, { status: 'queued' });
    if (!moved || Number(moved.updated) === 0) continue;
    await io.queuePublish('reminder', { reminderId: reminder.id });
    queued += 1;
  }

  return { due, queued };
}
