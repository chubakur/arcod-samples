// SLA by severity. The sweep re-notifies open incidents that nobody
// acknowledged in time; the row's escalated flag makes a retry harmless.
const SLA_SECONDS = { SEV1: 300, SEV2: 900, SEV3: 3600, SEV4: 4 * 3600 };

export async function runSweep(io, nowMs) {
  const now = Number.isFinite(nowMs) ? nowMs : Date.now();
  const page = await io.find('Incident', { where: { status: 'open' }, limit: 500 });
  let breached = 0;
  let escalated = 0;
  for (const row of page.items || []) {
    if (row.ackedAt || row.escalated) continue;
    const sla = (SLA_SECONDS[row.severity] || SLA_SECONDS.SEV2) * 1000;
    if (now - Date.parse(row.openedAt) < sla) continue;
    breached += 1;
    await io.update('Incident', row.id, { escalated: true });
    await io.insert('IncidentEvent', {
      id: await io.new(),
      incidentId: row.id,
      kind: 'escalated',
      actor: 'system',
      detail: 'SLA ' + sla / 1000 + 's missed without acknowledgement',
      at: new Date(now).toISOString(),
    });
    await io.queuePublish('notify', row.id);
    escalated += 1;
  }
  return { breached, escalated };
}
