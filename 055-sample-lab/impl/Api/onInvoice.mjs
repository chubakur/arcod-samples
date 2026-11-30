// The Python service's invoice event: the letter carries totals from the
// payload, so this consumer needs no second read of the invoice record.
export async function onInvoice(input, io) {
  const id = String(input.sampleId || '');
  const sample = await io.fetch('Sample', id);
  if (!sample) return { ok: false, skipped: true };
  await io.mailSend({
    from: 'lab@sample.test',
    to: sample.patientEmail,
    subject: 'Invoice for sample ' + id,
    text: 'Test ' + sample.testCode + ': ' + input.amountCents + ' cents, '
      + 'coverage ' + input.coverageCents + ', to pay ' + input.patientCents + ' cents.',
  });
  return { ok: true, skipped: false };
}
