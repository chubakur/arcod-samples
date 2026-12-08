export async function prescription(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const row = await io.fetch('Prescription', String(input.prescriptionId || ''));
  if (!row) return { error: 'NotFound' };
  return { result: row };
}
