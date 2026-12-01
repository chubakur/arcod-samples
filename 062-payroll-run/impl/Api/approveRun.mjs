// Approval is the only step that talks to the bank. The Go banker re-validates
// every IBAN and builds the CSV; Node writes those bytes to S3, submits the
// batch, sends one remittance letter per employee and publishes the paid event
// on two independent topics (one consumer each, not a shared work queue).
const FROM = 'payroll@example.com';

function remittance(slip, run) {
  return {
    from: FROM,
    to: slip.employeeEmail,
    subject: 'Payslip ' + run.month + ' paid',
    text: 'Your ' + run.month + ' payroll was paid.\n'
      + 'employee: ' + slip.employeeName + '\n'
      + 'gross:    ' + (Number(slip.grossCents) / 100).toFixed(2) + ' EUR\n'
      + 'tax:      ' + (Number(slip.taxCents) / 100).toFixed(2) + ' EUR\n'
      + 'social:   ' + (Number(slip.socialCents) / 100).toFixed(2) + ' EUR\n'
      + 'net:      ' + (Number(slip.netCents) / 100).toFixed(2) + ' EUR\n'
      + 'reference: ' + String(run.bankRef || '-') + '\n',
  };
}

export async function approveRun(input, io) {
  const runId = String(input.runId || '').trim();
  if (!runId) return { error: 'NotFound' };
  const run = await io.fetch('PayRun', runId);
  if (!run) return { error: 'NotFound' };
  if (run.phase !== 'draft') return { error: 'Conflict' };

  const found = await io.find('Payslip', { where: { runId }, limit: 100 });
  const slips = found.items;
  if (slips.length === 0) return { error: 'Conflict' };

  const lines = slips.map((slip) => ({
    name: slip.employeeName,
    iban: slip.iban,
    netCents: slip.netCents,
    reference: run.month + '-' + slip.username,
  }));
  const linesJson = JSON.stringify(lines);

  let answer;
  try {
    answer = await io.remote('BankerApi', 'bankFile', {
      linesJson,
      expectedNetCents: run.netCents,
    });
  } catch (error) {
    return { error: 'Unavailable' };
  }
  const file = answer && answer.body != null ? answer.body : answer;
  if (!answer || Number(answer.status) >= 400 || !file) return { error: 'Unavailable' };
  if (!file.valid) {
    const reason = String(file.reason || 'bank file rejected').slice(0, 300);
    await io.update('PayRun', runId, { phase: 'blocked', failReason: reason });
    return { error: 'Conflict' };
  }

  const bankKey = 'payroll/' + runId + '/bank.csv';
  await io.blobPutBytes(bankKey, Buffer.from(String(file.csv || ''), 'utf8'), 'text/csv');

  let paid;
  try {
    paid = await io.remote('BankApi', 'submit', {
      runId,
      count: Number(file.count),
      netCents: Number(file.netCents),
      currency: 'EUR',
    });
  } catch (error) {
    await io.update('PayRun', runId, { phase: 'failed', failReason: 'bank unreachable' });
    return { error: 'Unavailable' };
  }
  const ack = paid && paid.body != null ? paid.body : paid;
  if (!paid || Number(paid.status) >= 400 || !ack || !ack.accepted) {
    await io.update('PayRun', runId, {
      phase: 'failed',
      failReason: 'bank refused: ' + String((ack && ack.message) || 'no reason'),
    });
    return { error: 'Unavailable' };
  }

  const at = new Date().toISOString();
  const bankRef = String(ack.ref);
  await io.update('PayRun', runId, {
    phase: 'paid',
    bankRef,
    bankKey,
    approvedAt: at,
  });
  const updated = { ...run, phase: 'paid', bankRef, bankKey, approvedAt: at };

  for (const slip of slips) {
    await io.mailSend(remittance(slip, updated));
  }

  try {
    await io.queuePublish('exports', { runId, linesJson });
    await io.queuePublish('audit', { runId, netCents: run.netCents });
  } catch (error) {
    console.error('approveRun: events were not published for ' + runId + ': '
      + String((error && error.message) || error));
  }
  return { result: updated };
}
