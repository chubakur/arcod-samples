// The timer that makes an unacked incident louder: level 1 pages the team,
// level 2 mails the on-call, level 3 stops. Every step is idempotent against
// the incident status it reads first, so a redelivered timer does nothing.
export async function escalate(input, io) {
  const incidentId = String(input.incidentId || '');
  const level = Number(input.level || 1);
  const view = await io.remote('LedgerApi', 'incident', { incidentId });
  if (view.status !== 200 || !view.body) return { ok: true, skipped: true };
  const incident = view.body;
  if (incident.status !== 'open') return { ok: true, settled: true };
  if (level > 3) return { ok: true, settled: true };

  const service = await io.remote('LedgerApi', 'service', { serviceId: String(incident.serviceId) });
  const oncall = service.status === 200 && service.body ? String(service.body.oncallEmail || '') : '';
  const label = 'SEV ' + incident.severity + ': ' + incident.title;

  if (level === 1) {
    const answer = await io.call('pager', 'POST', '/page', JSON.stringify({
      incidentId,
      title: incident.title,
      severity: incident.severity,
      level,
    }), { 'content-type': 'application/json' });
    if (answer.status >= 400) {
      // A pager outage must not lose the escalation: the timer retries.
      throw new Error('pager answered ' + answer.status);
    }
  }
  if (level === 2 && oncall) {
    await io.mailSend({
      from: 'desk@incident.test',
      to: oncall,
      subject: '[unacked] ' + label,
      text: 'The incident is still unacknowledged.\n\n' + label + '\nIncident: ' + incidentId + '\n',
    });
  }

  await io.remote('LedgerApi', 'addEntry', {
    incidentId,
    kind: 'escalated',
    actorId: 'desk',
    actorEmail: '',
    text: 'level ' + level + (level === 1 ? ' paged the team' : level === 2 ? ' mailed ' + oncall : ' gave up'),
  });
  await io.publish('incident:' + incidentId, { type: 'escalated', incidentId, level });

  if (level < 3) {
    await io.queuePublishLater('escalate', { incidentId, serviceId: String(incident.serviceId), level: level + 1 }, 8);
  }
  return { ok: true, incidentId, level };
}
