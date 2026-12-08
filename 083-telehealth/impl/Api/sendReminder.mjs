// The delayed reminder. A second delivery, or a visit already under way,
// does not mail twice.
export async function sendReminder(input, io) {
  const appointmentId = String(input.appointmentId || '');
  const row = await io.fetch('Appointment', appointmentId);
  if (!row) return { result: { ok: false } };
  if (Number(row.reminderSent) === 1) return { result: { ok: true, skipped: true } };
  if (String(row.status) !== 'booked' && String(row.status) !== 'covered') {
    return { result: { ok: true, skipped: true, status: row.status } };
  }
  await io.update('Appointment', appointmentId, { reminderSent: 1, updatedAt: new Date().toISOString() });
  await io.mailSend({
    from: 'clinic@telehealth.test',
    to: String(row.patientEmail),
    subject: 'Appointment reminder',
    text: 'Reminder: appointment ' + appointmentId + ' at ' + String(row.slotAt)
      + ' with ' + String(row.clinicianEmail) + '.' + String.fromCharCode(10),
  });
  return { result: { ok: true, mailed: true } };
}
