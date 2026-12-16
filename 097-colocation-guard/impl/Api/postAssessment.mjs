// Settlement assessed a batch. The queued -> assessed fence keeps the
// assessment row and contract counters exactly once on redelivery.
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
  const contractId = String(input.contractId || '').trim();
  if (!batchId || !contractId) return { ok: false, reason: 'missing_input' };
  const peakWatts = Number(input.peakWatts || 0);
  const energyWh = Number(input.energyWh || 0);
  const overageWh = Number(input.overageWh || 0);
  const overLimitMinutes = Number(input.overLimitMinutes || 0);
  const contractedKw = Number(input.contractedKw || 0);
  const readings = Number(input.readings || 0);
  const chargeCents = Number(input.chargeCents || 0);
  const tariffCentsPerKwh = Number(input.tariffCentsPerKwh || 0);
  const severity = String(input.severity || 'none').toLowerCase();
  const code = String(input.code || '');
  const pduId = String(input.pduId || '');
  const reason = String(input.reason || '');
  const summaryKey = String(input.summaryKey || '');
  const csvKey = String(input.csvKey || '');
  const now = new Date().toISOString();

  const batch = await io.fetch('Batch', batchId);
  if (!batch) return { ok: false, reason: 'batch_missing' };
  const fenced = await io.updateWhere('Batch', { id: batchId, state: 'queued' }, {
    state: 'assessed',
    peakWatts,
    energyWh,
    overageWh,
    overLimitMinutes,
    severity,
    chargeCents,
    summaryKey,
    csvKey,
    updatedAt: now,
  });
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  const existing = postRowsOf(await io.find('Assessment', { where: { batchId }, limit: 1 }));
  if (existing.length === 0) {
    await io.insert('Assessment', {
      id: 'as-' + batchId,
      batchId,
      contractId,
      code,
      pduId,
      readings,
      peakWatts,
      energyWh,
      overageWh,
      overLimitMinutes,
      contractedKw,
      severity,
      chargeCents,
      tariffCentsPerKwh,
      reason,
      createdAt: now,
    });
  }

  const contract = await io.fetch('Contract', contractId);
  if (contract) {
    const state = String(contract.state || 'active');
    const nextSeverity = worseSeverity(String(contract.severity || 'none'), severity);
    const nextState = chargeCents > 0 ? 'over_budget' : (state === 'active' ? 'clear' : state);
    const nextPeak = Math.max(Number(contract.peakWatts || 0), peakWatts);
    await io.updateWhere('Contract', { id: contractId }, {
      peakWatts: nextPeak,
      totalEnergyWh: { inc: energyWh },
      totalOverageWh: { inc: overageWh },
      totalChargeCents: { inc: chargeCents },
      severity: nextSeverity,
      state: nextState,
      batches: { inc: 1 },
      updatedAt: now,
    });
    if (chargeCents > 0) {
      const customerEmail = String(contract.customerEmail || '');
      if (customerEmail) {
        await io.mailSend({
          from: 'power@colocation.test',
          to: customerEmail,
          subject: 'Power overage alert: ' + (code || contract.code || contractId) + ' (' + severity + ')',
          text: 'Contract ' + (code || contract.code || contractId) + ' (' + contractId + ')' + '\n'
            + 'Batch ' + batchId + ' on PDU ' + pduId + ' exceeded the ' + contractedKw + ' kW contract.' + '\n'
            + 'Peak: ' + peakWatts + ' W; minutes over limit: ' + overLimitMinutes + '\n'
            + 'Energy: ' + energyWh + ' Wh; overage: ' + overageWh + ' Wh' + '\n'
            + 'Severity: ' + severity + ' (' + reason + ')' + '\n'
            + 'Charge: ' + chargeCents + ' cents at ' + tariffCentsPerKwh + ' cents/kWh' + '\n',
        });
      }
    }
  }
  return { ok: true, batchId, contractId, severity, chargeCents };
}
