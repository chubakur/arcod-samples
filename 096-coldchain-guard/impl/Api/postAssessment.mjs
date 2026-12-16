// Assessment arrived from Python. The queued -> assessed fence keeps the
// excursion and the shipment counters exactly once on redelivery. The Node
// service is the only SQL writer.
function postRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

function severityRank(value) {
  const name = String(value || 'none').toLowerCase();
  if (name === 'critical') return 3;
  if (name === 'major') return 2;
  if (name === 'minor') return 1;
  return 0;
}

function worseSeverity(left, right) {
  return severityRank(right) > severityRank(left) ? String(right) : String(left || 'none');
}

export async function postAssessment(input, io) {
  const batchId = String(input.batchId || '').trim();
  const shipmentId = String(input.shipmentId || '').trim();
  if (!batchId || !shipmentId) return { ok: false, reason: 'missing_input' };
  const lostUnits = Number(input.lostUnits || 0);
  const severity = String(input.severity || 'none').toLowerCase();
  const readings = Number(input.readings || 0);
  const minTempX10 = Number(input.minTempX10 || 0);
  const maxTempX10 = Number(input.maxTempX10 || 0);
  const excursionMinutes = Number(input.excursionMinutes || 0);
  const limitMinX10 = Number(input.limitMinX10 || 0);
  const limitMaxX10 = Number(input.limitMaxX10 || 0);
  const units = Number(input.units || 0);
  const lotCode = String(input.lotCode || '');
  const reason = String(input.reason || '');
  const summaryKey = String(input.summaryKey || '');
  const csvKey = String(input.csvKey || '');
  const now = new Date().toISOString();

  const batch = await io.fetch('Batch', batchId);
  if (!batch) return { ok: false, reason: 'batch_missing' };
  const fenced = await io.updateWhere('Batch', { id: batchId, state: 'queued' }, {
    state: 'assessed',
    minTempX10,
    maxTempX10,
    excursionMinutes,
    lostUnits,
    severity,
    summaryKey,
    csvKey,
    updatedAt: now,
  });
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  const existing = postRowsOf(await io.find('Excursion', { where: { batchId }, limit: 1 }));
  if (existing.length === 0) {
    await io.insert('Excursion', {
      id: 'exc-' + batchId,
      batchId,
      shipmentId,
      lotCode,
      minTempX10,
      maxTempX10,
      limitMinX10,
      limitMaxX10,
      excursionMinutes,
      lostUnits,
      severity,
      reason,
      createdAt: now,
    });
  }

  const shipment = await io.fetch('Shipment', shipmentId);
  if (shipment) {
    const totalLost = Number(shipment.lostUnits || 0) + lostUnits;
    const nextSeverity = worseSeverity(String(shipment.severity || 'none'), severity);
    const nextState = totalLost > 0 ? 'quarantined' : 'clear';
    await io.updateWhere('Shipment', { id: shipmentId }, {
      lostUnits: { inc: lostUnits },
      severity: nextSeverity,
      state: nextState,
      batches: { inc: 1 },
      updatedAt: now,
    });
    if (lostUnits > 0) {
      const siteEmail = String(shipment.siteEmail || '');
      if (siteEmail) {
        await io.mailSend({
          from: 'coldchain@coldchain.test',
          to: siteEmail,
          subject: 'Cold-chain alert: ' + (lotCode || shipment.lotCode || shipmentId) + ' (' + severity + ')',
          text: 'Shipment ' + (lotCode || shipment.lotCode || shipmentId) + ' (' + shipmentId + ')'
            + ' had a cold-chain excursion in batch ' + batchId + '.' + String.fromCharCode(10)
            + 'Readings: ' + readings + ', min ' + minTempX10 + ' / max ' + maxTempX10
            + ' (window ' + limitMinX10 + '..' + limitMaxX10 + ')' + String.fromCharCode(10)
            + 'Minutes outside window: ' + excursionMinutes + String.fromCharCode(10)
            + 'Lost units: ' + lostUnits + ' of ' + units + String.fromCharCode(10)
            + 'Severity: ' + severity + ' (' + reason + ')' + String.fromCharCode(10),
        });
      }
    }
  }
  return { ok: true, batchId, shipmentId, severity, lostUnits };
}
