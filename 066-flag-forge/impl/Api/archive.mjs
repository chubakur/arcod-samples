// The archive consumer is the only writer of the ClickHouse table. It gets
// the event after the Python tally has seen it, so a ClickHouse outage delays
// the lake but never loses the tally (the job retries and then dead-letters).
export async function archive(input, io) {
  const kind = String(input.kind || '');
  const experimentId = String(input.experimentId || '');
  if (!experimentId) return { result: { skipped: true } };
  if (kind !== 'exposure' && kind !== 'conversion') return { result: { skipped: true } };

  await io.olapAppend('Telemetry', {
    id: await io.new(),
    kind,
    experimentId,
    flagKey: String(input.flagKey || ''),
    variant: String(input.variant || ''),
    subjectId: String(input.subjectId || ''),
    at: String(input.at || new Date().toISOString()),
  });
  return { result: { archived: true } };
}
