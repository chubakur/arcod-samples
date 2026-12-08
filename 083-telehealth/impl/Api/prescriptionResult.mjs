export async function prescriptionResult(input, io) {
  const prescriptionId = String(input.prescriptionId || '');
  const row = await io.fetch('Prescription', prescriptionId);
  if (!row) return { result: { ok: false } };
  const patient = await io.fetch('Patient', String(row.patientId));
  if (!patient || !patient.email) return { result: { ok: true, skipped: true } };
  const status = String(input.status || row.status);
  await io.mailSend({
    from: 'pharmacy@telehealth.test',
    to: String(patient.email),
    subject: 'Prescription ' + status,
    text: 'Prescription ' + prescriptionId + ' for ' + String(row.drug)
      + ' is ' + status + '.' + String.fromCharCode(10)
      + String(input.note || row.note || '') + String.fromCharCode(10),
  });
  return { result: { ok: true, status } };
}
