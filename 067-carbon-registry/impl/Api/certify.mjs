// The certificate is an artifact of the retirement, not of the request: a
// certificate whose row already has a key is left alone, so a retry does not
// mail the beneficiary twice.
export async function certify(input, io) {
  const retirementId = String(input.retirementId || '');
  const beneficiary = String(input.beneficiary || '');
  const quantity = Number(input.quantity || 0);
  const view = await io.remote('LedgerApi', 'batch', { batchId: String(input.batchId || '') });
  if (view.status === 404 || !view.body) return { result: { skipped: true } };
  const retirement = (view.body.retirements || []).find((row) => row.id === retirementId);
  if (!retirement) return { result: { skipped: true } };
  if (retirement.certificateKey) return { result: { skipped: true } };

  const project = view.body.project;
  const batch = view.body.batch;
  const text = [
    'CARBON RETIREMENT CERTIFICATE',
    'certificate: ' + retirementId,
    'project: ' + project.name + ' (' + project.code + ', ' + project.country + ')',
    'methodology: ' + project.methodology,
    'vintage: ' + batch.vintage,
    'batch: ' + batch.id,
    'serials: ' + batch.serialStart + '-' + batch.serialEnd,
    'quantity: ' + quantity + ' tCO2e',
    'beneficiary: ' + beneficiary,
    'retiredAt: ' + retirement.createdAt,
    '',
  ].join('\n');
  const key = 'certificates/' + retirementId + '.txt';
  await io.blobPutBytes(key, Buffer.from(text, 'utf8'), 'text/plain; charset=utf-8');
  const saved = await io.remote('LedgerApi', 'setCertificate', { retirementId, certificateKey: key });
  if (saved.status !== 200) throw new Error('ledger answered ' + saved.status);

  await io.mailSend({
    from: 'registry@carbon.test',
    to: beneficiary,
    subject: 'Retirement certificate ' + project.code + ' ' + quantity + ' tCO2e',
    text: 'Your retirement is registered.\n'
      + 'Certificate: ' + key + '\n'
      + 'Project: ' + project.name + ' (' + project.code + ')\n'
      + 'Vintage: ' + batch.vintage + ', serials ' + batch.serialStart + '-' + batch.serialEnd + '\n'
      + 'Quantity: ' + quantity + ' tCO2e\n',
  });
  return { result: { certificateKey: key } };
}
