// One clean alert: open or attach, one ClickHouse row, one websocket event,
// one escalation timer. The timer is a delayed queue message, not a sleep in
// the body, so a restart cannot lose it.
export async function alert(input, io) {
  const alertId = String(input.alertId || '');
  const serviceId = String(input.serviceId || '');
  const fingerprint = String(input.fingerprint || '');
  const title = String(input.title || '');
  const severity = String(input.severity || 'SEV3');
  const rule = String(input.rule || '');
  const source = String(input.source || '');
  const count = Number(input.count || 1);
  if (!alertId || !serviceId || !fingerprint || !title) return { ok: true, skipped: true };

  const answer = await io.remote('LedgerApi', 'openOrAttach', {
    serviceId,
    fingerprint,
    title,
    severity,
    commanderId: '',
    commanderEmail: '',
  });
  if (answer.status !== 201 || !answer.body) throw new Error('ledger answered ' + answer.status);
  const incident = answer.body.incident;
  const created = answer.body.created === true;

  if (!created) {
    const attached = await io.remote('LedgerApi', 'attachAlert', { incidentId: incident.id });
    if (attached.status !== 200) throw new Error('ledger answered ' + attached.status + ' for attachAlert');
  }

  await io.olapAppend('AlertEvent', {
    id: alertId,
    incidentId: incident.id,
    serviceId,
    rule,
    severity,
    source,
    ts: new Date().toISOString(),
  });

  if (created) {
    await io.remote('LedgerApi', 'addEntry', {
      incidentId: incident.id,
      kind: 'opened',
      actorId: 'edge',
      actorEmail: '',
      text: title + ' (' + rule + ' via ' + source + ')',
    });
    await io.queuePublishLater('escalate', { incidentId: incident.id, serviceId, level: 1 }, 8);
  }

  await io.publish('incident:' + incident.id, {
    type: created ? 'opened' : 'attached',
    incidentId: incident.id,
    title,
    severity,
    rule,
    count,
    alerts: Number(incident.alerts || 0) + (created ? 0 : 1),
  });
  return { ok: true, incidentId: incident.id, created };
}
