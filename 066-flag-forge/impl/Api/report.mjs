// The bytes the conclusion wrote, not a rendered view: an operator can diff
// the download against the rows the statistics service returned.
export async function report(input, io) {
  const actor = await io.actor();
  const experimentId = String(input.experimentId || '');
  const row = await io.fetch('Experiment', experimentId);
  if (!row) return { error: 'NotFound' };
  const flag = await io.fetch('Flag', row.flagId);
  if (!flag || flag.ownerId !== actor.id) return { error: 'Forbidden' };
  if (!row.reportKey) return { error: 'Unavailable' };

  const bytes = await io.blobGetBytes(row.reportKey);
  return { result: Buffer.from(bytes) };
}
