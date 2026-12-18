// Enters a prescription for a branch and drug. The snapshot goes to S3 for
// Go Labeler; the SQL row stays pending until finalizePrescription fences it.
export async function createPrescription(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist')) return { error: 'Forbidden' };
  const branchId = String(input.branchId || '').trim();
  const number = String(input.number || '').trim().toUpperCase();
  const patientEmail = String(input.patientEmail || '').trim().toLowerCase();
  const drugSku = String(input.drugSku || '').trim().toUpperCase();
  const quantity = Number(input.quantity);
  const doctor = String(input.doctor || '').trim();
  if (!branchId || !drugSku) return { error: 'Invalid' };
  if (!/^RX-[0-9]{4}$/.test(number)) return { error: 'Invalid' };
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(patientEmail)) return { error: 'Invalid' };
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > 100) return { error: 'Invalid' };
  if (doctor.length < 2 || doctor.length > 100) return { error: 'Invalid' };
  const branch = await io.fetch('Branch', branchId);
  if (!branch) return { error: 'NotFound' };
  const drugFound = await io.find('Drug', { where: { sku: drugSku }, limit: 1 });
  const drugs = Array.isArray(drugFound) ? drugFound : ((drugFound && drugFound.items) || []);
  if (drugs.length === 0) return { error: 'NotFound' };
  const drug = drugs[0];
  const dupFound = await io.find('Prescription', { where: { number }, limit: 1 });
  const dups = Array.isArray(dupFound) ? dupFound : ((dupFound && dupFound.items) || []);
  if (dups.length > 0) return { error: 'Conflict' };
  const id = await io.new();
  const now = new Date().toISOString();
  const prescriptionKey = 'prescriptions/' + id + '.json';
  const snapshot = {
    prescriptionId: id,
    number,
    branchId,
    branchCode: String(branch.code || ''),
    patientEmail,
    drugSku,
    drugName: String(drug.name || ''),
    quantity,
    doctor,
    insuranceCovered: drug.insuranceCovered === true,
    unitPriceCents: Number(drug.priceCents || 0),
    createdAt: now,
  };
  await io.blobPut(prescriptionKey, JSON.stringify(snapshot), 'application/json');
  const row = {
    id,
    number,
    branchId,
    branchCode: snapshot.branchCode,
    patientEmail,
    drugSku,
    drugName: snapshot.drugName,
    quantity,
    doctor,
    insuranceCovered: snapshot.insuranceCovered,
    state: 'pending',
    reason: '',
    lotId: '',
    batchNo: '',
    markingCode: '',
    gtin: '',
    verifyNo: '',
    unitPriceCents: snapshot.unitPriceCents,
    totalCents: 0,
    rebateCents: 0,
    coveredCents: 0,
    copayCents: 0,
    preparedKey: '',
    labelKey: '',
    actKey: '',
    dispensedAt: '',
    returnedAt: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Prescription', row);
  await io.queuePublish('prescription_entered', {
    prescriptionId: id,
    prescriptionKey,
    branchId,
    drugSku,
  });
  return {
    result: {
      prescriptionId: id,
      prescriptionKey,
      number,
      patientEmail,
      branchCode: snapshot.branchCode,
      drugSku,
      quantity,
    },
  };
}
