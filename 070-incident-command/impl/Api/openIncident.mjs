// The manual door: a human opens an incident without waiting for a webhook.
// The fingerprint is synthetic, because "manual" is not a storm.
export async function openIncident(input, io) {
  const actor = await io.actor();
  const serviceId = String(input.serviceId || '').trim();
  const title = String(input.title || '').trim();
  const severity = String(input.severity || 'SEV3').trim().toUpperCase();
  if (!serviceId || !title) return { error: 'Invalid' };

  const service = await io.remote('LedgerApi', 'service', { serviceId });
  if (service.status === 404 || !service.body) return { error: 'NotFound' };

  const fingerprint = 'manual:' + (await io.new());
  const answer = await io.remote('LedgerApi', 'openOrAttach', {
    serviceId,
    fingerprint,
    title,
    severity,
    commanderId: String(actor.id || ''),
    commanderEmail: String(actor.email || ''),
  });
  if (answer.status !== 201 || !answer.body) throw new Error('ledger answered ' + answer.status);
  const incident = answer.body.incident;
  await io.remote('LedgerApi', 'addEntry', {
    incidentId: incident.id,
    kind: 'opened',
    actorId: String(actor.id || ''),
    actorEmail: String(actor.email || ''),
    text: title,
  });
  await io.publish('incident:' + incident.id, { type: 'opened', incidentId: incident.id, title, severity });
  await io.queuePublishLater('escalate', { incidentId: incident.id, serviceId, level: 1 }, 15);
  return { result: incident };
}
