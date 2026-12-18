export async function prescription(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('pharmacist') && !roles.includes('admin')) return { error: 'Forbidden' };
  const prescriptionId = String(input.prescriptionId || '').trim();
  if (!prescriptionId) return { error: 'Invalid' };
  const row = await io.fetch('Prescription', prescriptionId);
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
