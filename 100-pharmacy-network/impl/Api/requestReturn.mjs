// Pharmacist starts a return for a dispensed prescription. The snapshot goes
// to S3 for Python Returner; the lot is restocked only after the RMA decision.
const RETURN_REASONS = ['sealed_damage', 'opened', 'adverse_event', 'expired'];

export async function requestReturn(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist')) return { error: 'Forbidden' };
  const prescriptionId = String(input.prescriptionId || '').trim();
  const reason = String(input.reason || '').trim().toLowerCase();
  if (!prescriptionId || !reason) return { error: 'Invalid' };
  if (!RETURN_REASONS.includes(reason)) return { error: 'Invalid' };
  const row = await io.fetch('Prescription', prescriptionId);
  if (!row) return { error: 'NotFound' };
  if (String(row.state || '') !== 'dispensed') return { error: 'Conflict' };
  const existing = await io.find('ReturnRequest', { where: { prescriptionId }, limit: 1 });
  const rows = Array.isArray(existing) ? existing : ((existing && existing.items) || []);
  if (rows.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const returnKey = 'returns/' + id + '.json';
  const snapshot = {
    returnId: id,
    prescriptionId,
    number: String(row.number || ''),
    patientEmail: String(row.patientEmail || ''),
    branchId: String(row.branchId || ''),
    branchCode: String(row.branchCode || ''),
    drugSku: String(row.drugSku || ''),
    drugName: String(row.drugName || ''),
    quantity: Number(row.quantity || 0),
    unitPriceCents: Number(row.unitPriceCents || 0),
    lotId: String(row.lotId || ''),
    batchNo: String(row.batchNo || ''),
    markingCode: String(row.markingCode || ''),
    reason,
    createdAt: now,
  };
  await io.blobPut(returnKey, JSON.stringify(snapshot), 'application/json');
  const req = {
    id,
    prescriptionId,
    number: snapshot.number,
    patientEmail: snapshot.patientEmail,
    branchId: snapshot.branchId,
    branchCode: snapshot.branchCode,
    drugSku: snapshot.drugSku,
    drugName: snapshot.drugName,
    quantity: snapshot.quantity,
    unitPriceCents: snapshot.unitPriceCents,
    lotId: snapshot.lotId,
    batchNo: snapshot.batchNo,
    markingCode: snapshot.markingCode,
    reason,
    state: 'pending',
    rmaNo: '',
    creditCents: 0,
    actKey: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('ReturnRequest', req);
  await io.queuePublish('return_requested', {
    returnId: id,
    prescriptionId,
    returnKey,
  });
  return {
    result: {
      returnId: id,
      returnKey,
      prescriptionId,
      state: 'pending',
    },
  };
}
