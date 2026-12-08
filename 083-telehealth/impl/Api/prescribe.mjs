// A prescription starts pending. Go checks the allergy list before it is
// approved, so the door never declares a drug safe.
export async function prescribe(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const appointmentId = String(input.appointmentId || '');
  const drug = String(input.drug || '');
  const dose = String(input.dose || '');
  const refills = Number(input.refills || 0);
  if (!drug || !dose || refills < 0) return { error: 'Invalid' };
  const row = await io.fetch('Appointment', appointmentId);
  if (!row) return { error: 'NotFound' };
  const patient = await io.fetch('Patient', String(row.patientId));
  if (!patient || String(patient.ownerId) !== String(actor.id)) return { error: 'Forbidden' };
  if (!['live', 'completed', 'settled'].includes(String(row.status))) return { error: 'Invalid' };

  const id = await io.new();
  const now = new Date().toISOString();
  await io.insert('Prescription', {
    id,
    appointmentId,
    patientId: String(row.patientId),
    drug,
    dose,
    refills,
    status: 'pending',
    note: '',
    createdAt: now,
  });
  await io.queuePublish('prescription_requested', {
    prescriptionId: id,
    appointmentId,
    patientId: String(row.patientId),
    drug,
    dose,
  });
  return { result: { id, status: 'pending', note: '' } };
}
