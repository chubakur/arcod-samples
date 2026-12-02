export async function incident(input, io) {
  const incidentId = String(input.incidentId || '').trim();
  const view = await io.remote('LedgerApi', 'incident', { incidentId });
  if (view.status === 404 || !view.body) return { error: 'NotFound' };
  const timeline = await io.remote('LedgerApi', 'timeline', { incidentId });
  const evidence = await io.remote('LedgerApi', 'listEvidence', { incidentId });
  return {
    result: {
      incident: view.body,
      timeline: timeline.status === 200 && Array.isArray(timeline.body) ? timeline.body : [],
      evidence: evidence.status === 200 && Array.isArray(evidence.body) ? evidence.body : [],
    },
  };
}
