// A client reports what the edge told it: subject, experiment, variant. The
// variant is checked against the durable list, so a made-up bucket cannot
// inflate a treatment. The message goes to the same consumer as exposures.
export async function trackConversion(input, io) {
  const experimentId = String(input.experimentId || '');
  const subjectId = String(input.subjectId || '').trim();
  const variant = String(input.variant || '').trim();
  if (!subjectId || subjectId.length > 120) return { error: 'Invalid' };
  if (!variant) return { error: 'Invalid' };

  const experiment = await io.fetch('Experiment', experimentId);
  if (!experiment) return { error: 'NotFound' };
  if (experiment.state !== 'running') return { error: 'Conflict' };

  const variants = await io.find('Variant', { where: { flagId: experiment.flagId }, limit: 20 });
  const known = (variants.items || []).some((row) => row.name === variant);
  if (!known) return { error: 'Conflict' };

  await io.queuePublish('exposures', {
    kind: 'conversion',
    experimentId,
    flagKey: experiment.flagKey,
    variant,
    subjectId,
    at: new Date().toISOString(),
  });
  return { result: { accepted: true } };
}
