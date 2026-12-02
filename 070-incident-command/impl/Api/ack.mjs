// The API computes the SLA clock because the ledger stores strings, not
// durations: one arithmetic implementation, in the runtime that speaks dates.
async function ackSeconds(openedAt, now) {
  const from = Date.parse(String(openedAt || ''));
  if (Number.isNaN(from)) return 0;
  return Math.max(0, Math.round((now - from) / 1000));
}

export async function ack(input, io) {
  const actor = await io.actor();
  const incidentId = String(input.incidentId || '').trim();
  const note = String(input.note || '').trim();
  if (!incidentId) return { error: 'Invalid' };

  const view = await io.remote('LedgerApi', 'incident', { incidentId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  const before = view.body;
  const mtta = before.status === 'open' ? await ackSeconds(before.openedAt, Date.now()) : 0;

  const answer = await io.remote('LedgerApi', 'ack', {
    incidentId,
    actorId: String(actor.id || ''),
    actorEmail: String(actor.email || ''),
    mttaSeconds: mtta,
  });
  if (answer.status !== 200 || !answer.body) throw new Error('ledger answered ' + answer.status);
  const after = answer.body;

  await io.remote('LedgerApi', 'addEntry', {
    incidentId,
    kind: 'ack',
    actorId: String(actor.id || ''),
    actorEmail: String(actor.email || ''),
    text: note || 'acknowledged',
  });
  await io.publish('incident:' + incidentId, {
    type: 'ack',
    incidentId,
    status: after.status,
    mttaSeconds: after.mttaSeconds,
  });
  return { result: after };
}
