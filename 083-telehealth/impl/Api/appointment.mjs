export async function appointment(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const appointmentId = String(input.appointmentId || '');
  const row = await io.fetch('Appointment', appointmentId);
  if (!row) return { error: 'NotFound' };
  const patient = await io.fetch('Patient', String(row.patientId));
  if (!patient || String(patient.ownerId) !== String(actor.id)) return { error: 'Forbidden' };
  return { result: row };
}
