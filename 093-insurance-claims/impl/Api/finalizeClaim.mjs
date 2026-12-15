function finalizeRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

function textOf(raw) {
  if (raw == null) return '';
  if (typeof raw === 'string') return raw;
  return Buffer.from(raw).toString('utf8');
}

export async function finalizeClaim(input, io) {
  const claimId = String(input.claimId || '');
  const riskLevel = String(input.riskLevel || '');
  const reserveCents = Number(input.reserveCents || 0);
  const payableCents = Number(input.payableCents || 0);
  const csvKey = String(input.csvKey || '');
  if (!claimId) return { ok: false, reason: 'missing_input' };
  const row = await io.fetch('Claim', claimId);
  if (!row) return { ok: false, reason: 'claim_missing' };
  const state = String(row.state);
  if (state === 'paid' || state === 'investigation') return { ok: true, skipped: true };

  const now = new Date().toISOString();
  const holderEmail = String(row.holderEmail || '').toLowerCase();
  const policyNo = String(row.policyNo || '');
  const policy = await io.fetch('Policy', String(row.policyId));
  const product = String((policy && policy.product) || '');

  if (riskLevel === 'high' || payableCents <= 0) {
    await io.update('Claim', claimId, {
      state: 'investigation',
      riskLevel,
      reserveCents,
      payableCents: 0,
      updatedAt: now,
    });
    try {
      await io.mailSend({
        from: 'claims@insurer.test',
        to: holderEmail,
        subject: 'Claim ' + policyNo + ' under review',
        text: 'Your claim was flagged for manual review. An adjuster will contact you.' + String.fromCharCode(10),
      });
    } catch (err) {
      // The claim stays in investigation; email is retried by the job policy.
      throw err;
    }
    await io.olapAppend('LossMetric', {
      id: claimId,
      claimId,
      policyId: String(row.policyId),
      product,
      amountCents: Number(row.amountCents || 0),
      reserveCents,
      payableCents: 0,
      approved: false,
      at: now,
    });
    return { ok: true, status: 'investigation', claimId };
  }

  const rawCsv = textOf(await io.blobGetBytes(csvKey));
  if (!rawCsv) return { ok: false, reason: 'schedule_missing' };
  const lines = rawCsv.split(String.fromCharCode(10)).map((line) => line.trim()).filter((line) => line.length > 0);
  const schedule = [];
  for (let i = 1; i < lines.length; i += 1) {
    const cols = lines[i].split(',');
    if (cols.length < 5) continue;
    schedule.push({
      installment: Number(cols[2]),
      dueDate: cols[3],
      amountCents: Number(cols[4]),
    });
  }
  if (schedule.length === 0) return { ok: false, reason: 'schedule_empty' };

  const reply = await io.remote('Assessor', 'assess', {
    claimId,
    policyNo,
    amountCents: Number(row.amountCents || 0),
    reserveCents,
    riskLevel,
    evidenceCount: Number(row.evidenceCount || 0),
  });
  const aStatus = Number((reply || {}).status || 0);
  const aBody = (reply && reply.body) || {};
  if (aStatus < 200 || aStatus >= 300 || !aBody.accepted || !aBody.reference) {
    throw new Error('assessor rejected or failed: status ' + aStatus + ' ' + String(aBody.reason || ''));
  }
  const assessmentRef = String(aBody.reference);
  const approvedCents = Number(aBody.approvedCents || 0);
  if (approvedCents <= 0) {
    await io.update('Claim', claimId, { state: 'investigation', assessmentRef, updatedAt: now });
    return { ok: true, status: 'investigation', claimId };
  }

  const existing = finalizeRowsOf(await io.find('Payment', { where: { claimId }, limit: 100 }));
  const paidByInstallment = new Map();
  for (const payment of existing) paidByInstallment.set(Number(payment.installment), payment);

  let totalPaid = 0;
  let firstRef = '';
  for (const item of schedule) {
    let payment = paidByInstallment.get(item.installment);
    if (!payment) {
      const payReply = await io.remote('Payments', 'pay', {
        claimId,
        installment: item.installment,
        amountCents: item.amountCents,
        reference: assessmentRef,
      });
      const pStatus = Number((payReply || {}).status || 0);
      const pBody = (payReply && payReply.body) || {};
      if (pStatus < 200 || pStatus >= 300 || !pBody.paid || !pBody.reference) {
        throw new Error('payment failed: status ' + pStatus + ' ' + String(pBody.reason || ''));
      }
      const paidAt = new Date().toISOString();
      payment = {
        id: await io.new(),
        claimId,
        installment: item.installment,
        amountCents: item.amountCents,
        reference: String(pBody.reference),
        state: 'paid',
        paidAt,
        createdAt: paidAt,
      };
      await io.insert('Payment', payment);
    }
    totalPaid += Number(payment.amountCents || 0);
    if (!firstRef) firstRef = String(payment.reference || '');
  }

  await io.update('Claim', claimId, {
    state: 'paid',
    riskLevel,
    reserveCents,
    payableCents: approvedCents,
    installments: schedule.length,
    paidCents: totalPaid,
    assessmentRef,
    paymentRef: firstRef,
    updatedAt: now,
  });
  await io.mailSend({
    from: 'claims@insurer.test',
    to: holderEmail,
    subject: 'Claim ' + policyNo + ' paid',
    text: 'Your claim ' + claimId + ' has been approved and paid.' + String.fromCharCode(10)
      + 'Amount: ' + (totalPaid / 100).toFixed(2) + ' EUR in ' + schedule.length + ' installment(s).' + String.fromCharCode(10)
      + 'Assessment: ' + assessmentRef + String.fromCharCode(10)
      + 'Payment reference: ' + firstRef + String.fromCharCode(10),
  });
  await io.olapAppend('LossMetric', {
    id: claimId,
    claimId,
    policyId: String(row.policyId),
    product,
    amountCents: Number(row.amountCents || 0),
    reserveCents,
    payableCents: approvedCents,
    approved: true,
    at: now,
  });
  return { ok: true, status: 'paid', claimId, paidCents: totalPaid, installments: schedule.length };
}
