// The object is written first and the row second: a crash leaves an unreferenced
// object, never a row that points at nothing. The seal is a separate job, so
// the request does not wait for a hash.
export async function uploadEvidence(input, io) {
  const actor = await io.actor();
  const incidentId = String(input.incidentId || '').trim();
  const name = String(input.name || '').trim();
  const body = String(input.body || '');
  if (!incidentId || !name || body.length === 0) return { error: 'Invalid' };

  const view = await io.remote('LedgerApi', 'incident', { incidentId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };

  const evidenceId = await io.new();
  const key = 'evidence/' + incidentId + '/' + evidenceId + '.txt';
  const bytes = new TextEncoder().encode(body).length;
  try {
    await io.blobPut(key, body, 'text/plain; charset=utf-8');
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const row = await io.remote('LedgerApi', 'addEvidence', { incidentId, key, name, size: bytes });
  if (row.status !== 201 || !row.body) throw new Error('ledger answered ' + row.status);

  await io.remote('LedgerApi', 'addEntry', {
    incidentId,
    kind: 'evidence',
    actorId: String(actor.id || ''),
    actorEmail: String(actor.email || ''),
    text: name + ' (' + bytes + ' bytes)',
  });
  await io.queuePublish('evidence_seal', { evidenceId: row.body.id, incidentId });
  await io.publish('incident:' + incidentId, { type: 'evidence', incidentId, name, bytes });
  return { result: row.body };
}
