// Concluding is the trigger, not the calculation. The row moves to
// "concluding" and the job finishes it asynchronously, so an HTTP timeout
// cannot leave a half-written report.
export async function conclude(input, io) {
  const actor = await io.actor();
  const experimentId = String(input.experimentId || '');
  const row = await io.fetch('Experiment', experimentId);
  if (!row) return { error: 'NotFound' };
  const flag = await io.fetch('Flag', row.flagId);
  if (!flag || flag.ownerId !== actor.id) return { error: 'Forbidden' };
  if (row.state !== 'running') return { error: 'Conflict' };

  await io.update('Experiment', experimentId, { state: 'concluding' });
  await io.queuePublish('conclude', { experimentId });
  const updated = await io.fetch('Experiment', experimentId);
  return { result: updated };
}
