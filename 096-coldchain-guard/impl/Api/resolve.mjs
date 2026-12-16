// Quality releases or destroys a lot after assessment. Only a finished
// shipment (quarantined or clear) can get one disposition; critical lots
// cannot be released. The site is mailed with the decision.
export async function resolve(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('quality') && !roles.includes('admin')) return { error: 'Forbidden' };
  const shipmentId = String(input.shipmentId || '').trim();
  const decision = String(input.decision || '').trim().toLowerCase();
  const note = String(input.note || '').trim();
  if (!shipmentId) return { error: 'Invalid' };
  if (decision !== 'release' && decision !== 'destroy') return { error: 'Invalid' };
  if (note.length > 500) return { error: 'Invalid' };
  const shipment = await io.fetch('Shipment', shipmentId);
  if (!shipment) return { error: 'NotFound' };
  const state = String(shipment.state || '');
  if (state !== 'quarantined' && state !== 'clear') return { error: 'Conflict' };
  if (decision === 'release' && String(shipment.severity || '') === 'critical') return { error: 'Invalid' };
  const existing = await io.find('Disposition', { where: { shipmentId }, limit: 1 });
  const existingRows = Array.isArray(existing) ? existing : ((existing && existing.items) || []);
  if (existingRows.length > 0) return { error: 'Conflict' };

  const now = new Date().toISOString();
  const nextState = decision === 'release' ? 'released' : 'destroyed';
  await io.update('Shipment', shipmentId, { state: nextState, updatedAt: now });
  const id = await io.new();
  const row = {
    id,
    shipmentId,
    decision,
    note,
    decidedBy: String(actor.email || actor.id || 'quality'),
    createdAt: now,
  };
  await io.insert('Disposition', row);
  const siteEmail = String(shipment.siteEmail || '');
  if (siteEmail) {
    await io.mailSend({
      from: 'quality@coldchain.test',
      to: siteEmail,
      subject: 'Disposition: ' + String(shipment.lotCode || '') + ' ' + decision,
      text: 'Shipment ' + String(shipment.lotCode || '') + ' (' + shipmentId + ') is ' + nextState
        + '.' + String.fromCharCode(10)
        + 'Decision: ' + decision + String.fromCharCode(10)
        + 'Lost units: ' + String(shipment.lostUnits || 0) + ' of ' + String(shipment.units || 0)
        + String.fromCharCode(10)
        + (note ? 'Note: ' + note + String.fromCharCode(10) : ''),
    });
  }
  return { result: row };
}
