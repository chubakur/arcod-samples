// The upload is one JSON array. The edge computes VAT per line from the
// company's Python-owned rate and writes the exact bytes to S3. The Go
// validator reads the object back and returns a verdict; an accepted batch is
// registered with the tax authority and its receipt is written to S3.
//
// Node queue consumers and saga steps are not wired in this compiler build
// (arcod issue #82: bodies are keyed <service>/<op> but the consumer looks up
// the bare op name), so validation and settlement run in this request. The two
// remaining consumers are Go (archive) and Python (audit), which are wired.
const REJECT_FROM = 'clearing@tax.test';

function rejectionLetter(row, reason) {
  return {
    from: REJECT_FROM,
    to: row.companyEmail,
    subject: 'Invoice batch ' + row.id + ' was rejected',
    text: 'Your invoice batch was rejected.\n'
      + 'batch:  ' + row.id + '\n'
      + 'tax id: ' + row.taxId + '\n'
      + 'reason: ' + reason + '\n',
  };
}

function acceptanceLetter(row) {
  return {
    from: REJECT_FROM,
    to: row.companyEmail,
    subject: 'Invoice batch ' + row.id + ' accepted',
    text: 'Your invoice batch is registered.\n'
      + 'batch:     ' + row.id + '\n'
      + 'authority: ' + String(row.authorityRef || '-') + '\n'
      + 'invoices:  ' + String(row.invoiceCount) + '\n'
      + 'gross:     ' + (Number(row.grossCents) / 100).toFixed(2) + ' ' + row.currency + '\n'
      + 'receipt:   /v1/batches/' + row.id + '/receipt\n',
  };
}

async function reject(io, row, reason) {
  const now = new Date().toISOString();
  await io.update('Batch', row.id, {
    phase: 'rejected',
    failReason: reason,
    updatedAt: now,
    notifiedAt: now,
  });
  const failed = { ...row, phase: 'rejected', failReason: reason, updatedAt: now, notifiedAt: now };
  await io.mailSend(rejectionLetter(failed, reason));
  return { result: failed };
}

export async function createBatch(input, io) {
  const actor = await io.actor();
  const companyId = String(input.companyId || '').trim();
  const raw = String(input.invoicesJson || '');
  if (!companyId) return { error: 'Invalid' };
  if (!raw || raw.length > 200000) return { error: 'Invalid' };

  let lines;
  try {
    lines = JSON.parse(raw);
  } catch (error) {
    return { error: 'Invalid' };
  }
  if (!Array.isArray(lines) || lines.length < 1 || lines.length > 50) return { error: 'Invalid' };

  const company = await io.fetch('Company', companyId);
  if (!company) return { error: 'NotFound' };
  if (company.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const clean = [];
  let netCents = 0;
  let vatCents = 0;
  for (const line of lines) {
    if (line == null || typeof line !== 'object' || Array.isArray(line)) return { error: 'Invalid' };
    const number = String(line.number || '').trim();
    const net = Number(line.netCents);
    if (!number || number.length > 60) return { error: 'Invalid' };
    if (!Number.isInteger(net) || net < 0 || net > 100000000) return { error: 'Invalid' };
    const vat = Math.round((net * Number(company.vatRateBps)) / 10000);
    netCents += net;
    vatCents += vat;
    clean.push({ number, netCents: net });
  }
  if (netCents > 1000000000 || vatCents > 1000000000) return { error: 'Invalid' };

  const id = await io.new();
  const key = 'batches/' + id + '.json';
  const now = new Date().toISOString();
  const batch = {
    id,
    companyId,
    ownerId: actor.id,
    companyEmail: company.email,
    taxId: company.taxId,
    country: company.country,
    currency: company.currency,
    invoiceCount: clean.length,
    netCents,
    vatCents,
    grossCents: netCents + vatCents,
    phase: 'validating',
    objectKey: key,
    createdAt: now,
    updatedAt: now,
  };

  await io.blobPutBytes(key, Buffer.from(JSON.stringify(clean), 'utf8'), 'application/json');
  await io.insert('Batch', batch);
  for (const line of clean) {
    const vat = Math.round((line.netCents * Number(company.vatRateBps)) / 10000);
    await io.insert('Invoice', {
      id: await io.new(),
      batchId: id,
      number: line.number,
      netCents: line.netCents,
      vatCents: vat,
      grossCents: line.netCents + vat,
    });
  }

  // The validator needs the rate the edge used, but it is not a batch field.
  // Recover it from the first line's VAT is lossy, so read the company again.
  const rateBps = Number(company.vatRateBps);
  const answer = await io.remote('ValidatorApi', 'validate', {
    batchId: id,
    objectKey: key,
    rateBps,
    invoiceCount: batch.invoiceCount,
    netCents: batch.netCents,
    vatCents: batch.vatCents,
    grossCents: batch.grossCents,
  });
  if (!answer || Number(answer.status) >= 400) return reject(io, batch, 'validator unavailable');
  const verdict = answer.body == null ? answer : answer.body;
  if (!verdict || typeof verdict !== 'object') return reject(io, batch, 'validator returned no verdict');
  if (!verdict.valid) return reject(io, batch, String(verdict.reason || 'validation failed'));
  if (Number(verdict.netCents) !== batch.netCents
    || Number(verdict.vatCents) !== batch.vatCents
    || Number(verdict.grossCents) !== batch.grossCents) {
    return reject(io, batch, 'validator totals do not match the stored totals');
  }

  const paid = await io.remote('TaxApi', 'submit', {
    batchId: id,
    taxId: batch.taxId,
    amountCents: batch.grossCents,
  });
  if (!paid || Number(paid.status) >= 500) return reject(io, batch, 'tax authority unavailable');
  if (Number(paid.status) >= 400) return reject(io, batch, 'tax authority rejected the request');
  const receipt = paid.body == null ? paid : paid.body;
  if (!receipt || !receipt.accepted) {
    return reject(io, batch, 'authority rejected: ' + String((receipt && receipt.message) || 'no reason'));
  }

  const acceptedAt = new Date().toISOString();
  const receiptKey = 'receipts/' + id + '.txt';
  const receiptText = [
    'TAX INVOICE CLEARING RECEIPT',
    '============================',
    'batch:      ' + id,
    'tax id:     ' + batch.taxId,
    'authority:  ' + String(receipt.ref),
    'invoices:   ' + String(batch.invoiceCount),
    'net:        ' + (batch.netCents / 100).toFixed(2) + ' ' + batch.currency,
    'vat:        ' + (batch.vatCents / 100).toFixed(2) + ' ' + batch.currency,
    'gross:      ' + (batch.grossCents / 100).toFixed(2) + ' ' + batch.currency,
    'accepted:   ' + acceptedAt,
    '',
  ].join('\n');
  await io.blobPutBytes(receiptKey, Buffer.from(receiptText, 'utf8'), 'text/plain');

  await io.update('Batch', id, {
    phase: 'accepted',
    receiptKey,
    authorityRef: String(receipt.ref),
    updatedAt: acceptedAt,
    notifiedAt: acceptedAt,
  });
  const updated = {
    ...batch,
    phase: 'accepted',
    receiptKey,
    authorityRef: String(receipt.ref),
    updatedAt: acceptedAt,
    notifiedAt: acceptedAt,
  };
  try {
    await io.queuePublish('fingerprints', { batchId: id, objectKey: key });
    await io.queuePublish('accepted', { batchId: id, vatCents: batch.vatCents });
  } catch (error) {
    console.error('createBatch: events were not published for ' + id + ': ' + String((error && error.message) || error));
  }
  await io.mailSend(acceptanceLetter(updated));
  return { result: updated };
}
