// The Go worker's answer: close the order, write the report bytes, then ask
// the Python service for the invoice. Both writes are idempotent, so the
// retry policy cannot double-bill or lose the report.
export async function onResult(input, io) {
  const id = String(input.sampleId || '');
  const sample = await io.fetch('Sample', id);
  if (!sample) return { ok: false, skipped: true };
  if (sample.status === 'analyzed' && sample.invoiceId) return { ok: true, skipped: true };

  const analysis = (await io.get('analysis:' + id)) || {};
  const flag = String(analysis.flag || input.flag || 'unknown');
  const report = [
    'LAB REPORT ' + id,
    'patient: ' + sample.patientRef + ' <' + sample.patientEmail + '>',
    'test: ' + sample.testCode + ' value: ' + sample.value,
    'range: ' + (analysis.refLow ?? '?') + '..' + (analysis.refHigh ?? '?'),
    'flag: ' + flag,
    'priority: ' + sample.priority,
    '',
  ].join('\n');
  await io.blobPutBytes('reports/' + id + '.txt', Buffer.from(report, 'utf8'), 'text/plain');

  let invoice;
  try {
    const out = await io.remote('BillingApi', 'quote', {
      sampleId: id,
      testCode: sample.testCode,
      plan: sample.plan,
    });
    invoice = out.body;
  } catch (error) {
    return { ok: false, skipped: false };
  }

  await io.update('Sample', id, {
    status: 'analyzed',
    flag,
    analyzedAt: new Date().toISOString(),
    invoiceId: String(invoice.id),
  });
  return { ok: true, skipped: false };
}
