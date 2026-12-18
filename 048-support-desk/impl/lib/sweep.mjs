// SLA breach sweep. breachAlerted makes it idempotent: a second pass for the
// same ticket writes nothing.
export async function runSweep(io, at) {
  let breached = 0;
  for (const status of ['open', 'pending']) {
    const page = await io.find('Ticket', { where: { status }, limit: 500 });
    for (const row of page.items || []) {
      if (row.breachAlerted) continue;
      const due = Date.parse(row.slaDueAt);
      if (!Number.isFinite(due) || due > at) continue;

      breached += 1;
      await io.update('Ticket', row.id, { breachAlerted: true });
      const now = new Date(at).toISOString();
      await io.insert('Audit', {
        id: await io.new(),
        tenantId: row.tenantId,
        ticketId: row.id,
        actor: 'system',
        action: 'sla.breached',
        detail: 'due ' + row.slaDueAt,
        at: now,
      });
      await io.insert('Notification', {
        id: await io.new(),
        tenantId: row.tenantId,
        ticketId: row.id,
        userId: row.assignee || row.requester,
        kind: 'breach',
        text: 'SLA breached: ' + row.subject,
        readAt: null,
        createdAt: now,
      });
    }
  }
  return { breached };
}
