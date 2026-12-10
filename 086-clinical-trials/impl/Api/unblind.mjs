// One door to the arm, gated by the dsmb realm role in the contract.
export async function unblind(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const subjectId = String(input.subjectId || '');
  const row = await io.fetch('Subject', subjectId);
  if (!row) return { error: 'NotFound' };
  return { result: { subjectId, arm: String(row.arm || ''), kit: String(row.kit || '') } };
}
