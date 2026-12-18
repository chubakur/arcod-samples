// Returner decided the RMA. The pending -> approved / rejected fence keeps
// the restock, branch counter and mail exactly once on redelivery.
function rretRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

async function rretRefreshStock(io, branchId, branchCode, drugSku) {
  const found = await io.find('StockLot', { where: { branchId, drugSku }, limit: 500 });
  const lots = rretRowsOf(found)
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

export async function finalizeReturn(input, io) {
  const returnId = String(input.returnId || '').trim();
  if (!returnId) return { ok: false, reason: 'missing_input' };
  const row = await io.fetch('ReturnRequest', returnId);
  if (!row) return { ok: false, reason: 'return_missing' };
  if (String(row.state || '') !== 'pending') return { ok: true, skipped: true };
  const now = new Date().toISOString();
  const state = String(input.state || 'rejected') === 'approved' ? 'approved' : 'rejected';
  const rmaNo = String(input.rmaNo || '');
  const creditCents = Number(input.creditCents || 0);
  const actKey = String(input.actKey || '');
  const fenced = await io.updateWhere('ReturnRequest', { id: returnId, state: 'pending' }, {
    state,
    rmaNo: state === 'approved' ? rmaNo : '',
    creditCents: state === 'approved' ? creditCents : 0,
    actKey,
    updatedAt: now,
  });
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  const prescriptionId = String(row.prescriptionId || input.prescriptionId || '');
  const email = String(row.patientEmail || '').trim();
  const number = String(row.number || '');
  if (state === 'approved') {
    if (prescriptionId) {
      await io.updateWhere('Prescription', { id: prescriptionId }, {
        state: 'returned',
        returnedAt: now,
        actKey,
        updatedAt: now,
      });
    }
    const lotId = String(row.lotId || '');
    if (lotId) {
      await io.updateWhere('StockLot', { id: lotId }, {
        qty: { inc: Number(row.quantity || 0) },
        updatedAt: now,
      });
    }
    await io.updateWhere('Branch', { id: String(row.branchId || '') }, {
      returned: { inc: 1 },
      updatedAt: now,
    });
    await rretRefreshStock(io, String(row.branchId || ''), String(row.branchCode || ''), String(row.drugSku || ''));
    if (email) {
      await io.mailSend({
        from: 'pharmacy@pharmacy.test',
        to: email,
        subject: 'Return approved: ' + number,
        text: 'Branch: ' + String(row.branchCode || '') + '\\n'
          + 'Drug: ' + String(row.drugName || '') + ' x ' + Number(row.quantity || 0) + '\\n'
          + 'RMA: ' + rmaNo + '; credit: ' + creditCents + ' cents\\n',
      });
    }
    return { ok: true, returnId, state, creditCents };
  }

  if (email) {
    await io.mailSend({
      from: 'pharmacy@pharmacy.test',
      to: email,
      subject: 'Return rejected: ' + number,
      text: 'Branch: ' + String(row.branchCode || '') + '\\n'
        + 'Drug: ' + String(row.drugName || '') + '\\n'
        + 'Reason: ' + String(row.reason || '') + '\\n',
    });
  }
  return { ok: true, returnId, state };
}
