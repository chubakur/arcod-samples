// The websocket guard. A session topic is private to the patient who booked
// it; the handshake may carry the token as ?token= or as a header.
export async function canJoin(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const topic = String(input.topic || '');
  if (!topic.startsWith('session:')) return { result: false };
  const appointmentId = topic.slice('session:'.length);
  const row = await io.fetch('Appointment', appointmentId);
  if (!row) return { result: false };
  const patient = await io.fetch('Patient', String(row.patientId));
  return { result: Boolean(patient) && String(patient.ownerId) === String(actor.id) };
}
