async function resolveSeconds(openedAt, now) {
  const from = Date.parse(String(openedAt || ''));
  if (Number.isNaN(from)) return 0;
  return Math.max(0, Math.round((now - from) / 1000));
}

export async function resolve(input, io) {
  const actor = await io.actor();
  const incidentId = String(input.incidentId || '').trim();
  const note = String(input.note || '').trim();
  if (!incidentId) return { error: 'Invalid' };

  const view = await io.remote('LedgerApi', 'incident', { incidentId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  const before = view.body;
  const mttr = await resolveSeconds(before.openedAt, Date.now());

  const answer = await io.remote('LedgerApi', 'resolve', {
    incidentId,
    actorId: String(actor.id || ''),
    actorEmail: String(actor.email || ''),
    mttrSeconds: mttr,
  });
  if (answer.status !== 200 || !answer.body) throw new Error('ledger answered ' + answer.status);
  const after = answer.body;

  await io.remote('LedgerApi', 'addEntry', {
    incidentId,
    kind: 'resolved',
    actorId: String(actor.id || ''),
    actorEmail: String(actor.email || ''),
    text: note || 'resolved',
  });
  await io.publish('incident:' + incidentId, {
    type: 'resolved',
    incidentId,
    status: after.status,
    mttrSeconds: after.mttrSeconds,
  });
  return { result: after };
}
