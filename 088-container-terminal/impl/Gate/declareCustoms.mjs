// Only a box in the yard can be declared, and only once: screening is a
// state, not a button a caller can press twice.
export async function declareCustoms(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const containerId = String(input.containerId || '');
  const container = await io.fetch('Container', containerId);
  if (!container) return { error: 'NotFound' };
  if (String(container.state) !== 'yard') return { error: 'Conflict' };
  if (String(container.customs) !== 'pending') return { error: 'Conflict' };

  // The customs desk is an external system: the door asks it before anything
  // is booked, and a 5xx is a declared Unavailable, not a 500. A 4xx body is
  // still an answer (#86), so a refused code travels as a hold.
  const reply = await io.remote('CustomsGateway', 'screen', {
    code: String(container.code),
    shipper: String(container.shipper),
    valueCents: Number(container.declaredValueCents),
  });
  const status = Number((reply || {}).status || 0);
  if (status >= 500 || status === 0) return { error: 'Unavailable' };
  const decision = (reply && reply.body) || {};
  if (status < 200 || status >= 300 || !decision.reference) return { error: 'Unavailable' };

  await io.update('Container', containerId, { customs: 'screening' });
  await io.queuePublish('customs_requested', {
    containerId,
    code: String(container.code),
    manifestKey: String(container.manifestKey),
    shipper: String(container.shipper),
    declaredValueCents: Number(container.declaredValueCents),
    released: Boolean(decision.released),
    reference: String(decision.reference),
    dutyRateBp: Number(decision.dutyRateBp || 0),
  });
  return { result: { ok: true } };
}
