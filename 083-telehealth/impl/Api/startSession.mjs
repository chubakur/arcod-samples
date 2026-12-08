// The vendor mints the room; the appointment moves to live and the session
// topic hears about it. An uncovered visit never reaches the vendor.
export async function startSession(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const appointmentId = String(input.appointmentId || '');
  const row = await io.fetch('Appointment', appointmentId);
  if (!row) return { error: 'NotFound' };
  const patient = await io.fetch('Patient', String(row.patientId));
  if (!patient || String(patient.ownerId) !== String(actor.id)) return { error: 'Forbidden' };
  if (String(row.status) !== 'covered') return { error: 'Invalid' };

  let reply = null;
  try {
    reply = await io.remote('VideoVendor', 'room', {
      appointmentId,
      clinicianEmail: String(row.clinicianEmail),
    });
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const httpStatus = Number((reply && reply.status) || 0);
  if (httpStatus < 200 || httpStatus >= 300) return { error: 'Unavailable' };
  const body = (reply && reply.body) || {};
  const roomUrl = String(body.roomUrl || '');
  if (!roomUrl) return { error: 'Unavailable' };

  const now = new Date().toISOString();
  await io.update('Appointment', appointmentId, { status: 'live', roomUrl, updatedAt: now });
  await io.publish('session:' + appointmentId, { type: 'session', status: 'live', roomUrl });
  return { result: { id: appointmentId, status: 'live', copayCents: Number(row.copayCents || 0), roomUrl, claimId: String(row.claimId || '') } };
}
