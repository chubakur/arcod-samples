// The model drafts, the desk signs. The prompt is built from the ledger rows,
// so the draft cannot invent a timeline the database does not hold.
function pmSeconds(openedAt, closedAt) {
  const from = Date.parse(String(openedAt || ''));
  const to = Date.parse(String(closedAt || ''));
  if (Number.isNaN(from) || Number.isNaN(to)) return 0;
  return Math.max(0, Math.round((to - from) / 1000));
}

export async function postmortem(input, io) {
  const incidentId = String(input.incidentId || '').trim();
  const view = await io.remote('LedgerApi', 'incident', { incidentId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  const incident = view.body;
  const timeline = await io.remote('LedgerApi', 'timeline', { incidentId });
  const entries = timeline.status === 200 && Array.isArray(timeline.body) ? timeline.body : [];

  const lines = entries.map((entry) => '- ' + entry.at + ' ' + entry.kind + ': ' + entry.text);
  const prompt = [
    'Incident: ' + incident.title,
    'Service: ' + incident.serviceId,
    'Severity: ' + incident.severity,
    'Status: ' + incident.status,
    'Alerts: ' + incident.alerts,
    'Open for: ' + pmSeconds(incident.openedAt, incident.resolvedAt || new Date().toISOString()) + 's',
    'Timeline:',
    lines.join('\n') || '- (empty)',
    '',
    'Write a short postmortem: what happened, what made it better or worse, one action item.',
  ].join('\n');

  let reply;
  try {
    reply = await io.chat([{ role: 'user', content: prompt }], 'You write calm, factual incident postmortems.');
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const draft = String(reply.content || '');
  const key = 'postmortems/' + incidentId + '.md';
  const body = '# Postmortem: ' + incident.title + '\n\n' + draft + '\n';
  await io.blobPut(key, body, 'text/markdown; charset=utf-8');

  if (incident.commanderEmail) {
    await io.mailSend({
      from: 'desk@incident.test',
      to: String(incident.commanderEmail),
      subject: 'Postmortem draft: ' + incident.title,
      text: body,
    });
  }
  await io.remote('LedgerApi', 'addEntry', {
    incidentId,
    kind: 'postmortem',
    actorId: '',
    actorEmail: '',
    text: key,
  });
  return {
    result: {
      key,
      model: String(reply.model || ''),
      draft,
      bytes: new TextEncoder().encode(body).length,
    },
  };
}
