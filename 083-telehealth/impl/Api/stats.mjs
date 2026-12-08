export async function stats(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const patients = await io.count('Patient', {});
  const appointments = await io.count('Appointment', {});
  const covered = await io.count('Appointment', { where: { status: 'covered' } });
  const settled = await io.count('Appointment', { where: { status: 'settled' } });
  const claims = await io.count('Claim', {});
  const rows = await io.find('Claim', { limit: 500 });
  let approvedCents = 0;
  for (const row of (rows && rows.items) || []) approvedCents += Number(row.approvedCents || 0);
  return { result: { patients, appointments, covered, settled, claims, approvedCents } };
}
