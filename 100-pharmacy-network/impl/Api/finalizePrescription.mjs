// Dispenser approved or rejected the prescription. The pending -> dispensed /
// rejected fence keeps Dispense, lot decrement and branch counters exactly once
// on redelivery. SQL remains the stock source of truth: if the lot changed
// under us the prescription is rejected with stock_changed.
function rxRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

async function rxRefreshStock(io, branchId, branchCode, drugSku) {
  const found = await io.find('StockLot', { where: { branchId, drugSku }, limit: 500 });
  const lots = rxRowsOf(found)
    .filter((lot) => String(lot.state || '') === 'available' && Number(lot.qty || 0) > 0)
    .sort((a, b) => String(a.expiresOn || '').localeCompare(String(b.expiresOn || ''))
      || String(a.batchNo || '').localeCompare(String(b.batchNo || '')))
    .map((lot) => ({
      id: String(lot.id || ''),
      branchId,
      branchCode,
      batchNo: String(lot.batchNo || ''),
      markingCode: String(lot.markingCode || ''),
      gtin: String(lot.gtin || ''),
      expiresOn: String(lot.expiresOn || ''),
      qty: Number(lot.qty || 0),
      state: String(lot.state || ''),
    }));
  await io.blobPut('stock/' + branchId + '/' + drugSku + '.json', JSON.stringify(lots), 'application/json');
}

export async function finalizePrescription(input, io) {
  const prescriptionId = String(input.prescriptionId || '').trim();
  const preparedKey = String(input.preparedKey || '').trim();
  if (!prescriptionId || !preparedKey) return { ok: false, reason: 'missing_input' };
  const row = await io.fetch('Prescription', prescriptionId);
  if (!row) return { ok: false, reason: 'prescription_missing' };
  if (String(row.state || '') !== 'pending') return { ok: true, skipped: true };

  let prepared = {};
  try {
    const raw = await io.blobGet(preparedKey);
    prepared = JSON.parse(raw || '{}');
  } catch (err) {
    return { ok: false, reason: 'prepared_unreadable' };
  }
  const now = new Date().toISOString();
  const quantity = Number(prepared.quantity || row.quantity || 0);
  let approved = prepared.approved === true;
  let reason = String(prepared.reason || input.reason || '');
  const lotId = String(prepared.lotId || '');
  let stockDecremented = false;

  if (approved) {
    const lot = lotId ? await io.fetch('StockLot', lotId) : null;
    if (!lot || String(lot.state || '') !== 'available' || Number(lot.qty || 0) < quantity) {
      approved = false;
      reason = 'stock_changed';
    } else {
      const decremented = await io.updateWhere('StockLot', { id: lotId, qty: Number(lot.qty) }, {
        qty: Number(lot.qty) - quantity,
        updatedAt: now,
      });
      if (!decremented || Number(decremented.updated) <= 0) {
        approved = false;
        reason = 'stock_changed';
      } else {
        stockDecremented = true;
      }
    }
  }

  const nextState = approved ? 'dispensed' : 'rejected';
  const fenced = await io.updateWhere('Prescription', { id: prescriptionId, state: 'pending' }, {
    state: nextState,
    reason,
    lotId: approved ? lotId : '',
    batchNo: approved ? String(prepared.batchNo || '') : '',
    markingCode: approved ? String(prepared.markingCode || '') : '',
    gtin: approved ? String(prepared.gtin || '') : '',
    verifyNo: approved ? String(prepared.verifyNo || '') : '',
    unitPriceCents: approved ? Number(prepared.unitPriceCents || 0) : Number(row.unitPriceCents || 0),
    totalCents: approved ? Number(prepared.totalCents || 0) : 0,
    rebateCents: approved ? Number(prepared.rebateCents || 0) : 0,
    coveredCents: approved ? Number(prepared.coveredCents || 0) : 0,
    copayCents: approved ? Number(prepared.copayCents || 0) : 0,
    preparedKey,
    labelKey: approved ? String(prepared.labelKey || '') : '',
    dispensedAt: approved ? now : '',
    updatedAt: now,
  });
  if (!fenced || Number(fenced.updated) <= 0) {
    if (stockDecremented) {
      await io.updateWhere('StockLot', { id: lotId }, { qty: { inc: quantity }, updatedAt: now });
    }
    return { ok: true, skipped: true };
  }

  const email = String(prepared.patientEmail || row.patientEmail || '').trim();
  const number = String(prepared.number || row.number || '');
  if (approved) {
    const existing = rxRowsOf(await io.find('Dispense', { where: { prescriptionId }, limit: 1 }));
    if (existing.length === 0) {
      await io.insert('Dispense', {
        id: 'dp-' + prescriptionId,
        prescriptionId,
        number,
        patientEmail: email,
        branchId: String(row.branchId || ''),
        branchCode: String(row.branchCode || ''),
        drugSku: String(row.drugSku || ''),
        drugName: String(row.drugName || ''),
        quantity,
        lotId,
        batchNo: String(prepared.batchNo || ''),
        markingCode: String(prepared.markingCode || ''),
        gtin: String(prepared.gtin || ''),
        verifyNo: String(prepared.verifyNo || ''),
        unitPriceCents: Number(prepared.unitPriceCents || 0),
        totalCents: Number(prepared.totalCents || 0),
        rebateCents: Number(prepared.rebateCents || 0),
        coveredCents: Number(prepared.coveredCents || 0),
        copayCents: Number(prepared.copayCents || 0),
        labelKey: String(prepared.labelKey || ''),
        createdAt: now,
      });
    }
    await io.updateWhere('Branch', { id: String(row.branchId || '') }, {
      dispensed: { inc: 1 },
      copayCents: { inc: Number(prepared.copayCents || 0) },
      coveredCents: { inc: Number(prepared.coveredCents || 0) },
      updatedAt: now,
    });
    await rxRefreshStock(io, String(row.branchId || ''), String(row.branchCode || ''), String(row.drugSku || ''));
    if (email) {
      await io.mailSend({
        from: 'pharmacy@pharmacy.test',
        to: email,
        subject: 'Prescription dispensed: ' + number,
        text: 'Branch: ' + String(row.branchCode || '') + '\\n'
          + 'Drug: ' + String(row.drugName || '') + ' x ' + quantity + '\\n'
          + 'Batch: ' + String(prepared.batchNo || '') + '; verify: ' + String(prepared.verifyNo || '') + '\\n'
          + 'Total: ' + Number(prepared.totalCents || 0) + ' cents; rebate: ' + Number(prepared.rebateCents || 0)
          + '; covered: ' + Number(prepared.coveredCents || 0) + '; copay: ' + Number(prepared.copayCents || 0) + ' cents\\n',
      });
    }
    return { ok: true, prescriptionId, state: 'dispensed', copayCents: Number(prepared.copayCents || 0) };
  }

  if (email) {
    await io.mailSend({
      from: 'pharmacy@pharmacy.test',
      to: email,
      subject: 'Prescription rejected: ' + number,
      text: 'Branch: ' + String(row.branchCode || '') + '\\n'
        + 'Drug: ' + String(row.drugName || '') + '\\n'
        + 'Reason: ' + reason + '\\n',
    });
  }
  return { ok: true, prescriptionId, state: 'rejected', reason };
}
