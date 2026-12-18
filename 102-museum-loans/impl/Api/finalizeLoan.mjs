// Actuary decided the loan. pending -> insured/rejected fence keeps the
// InsurancePolicy row, artwork counters and mail exactly once on redelivery.
// A missing policy snapshot is an error, so the message is retried.
function flRows(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function finalizeLoan(input, io) {
  const loanId = String(input.loanId || '').trim();
  const policyKey = String(input.policyKey || '').trim();
  if (!loanId || !policyKey) return { ok: false, reason: 'missing_input' };
  const row = await io.fetch('Loan', loanId);
  if (!row) return { ok: false, reason: 'loan_missing' };
  if (String(row.state || '') !== 'pending') return { ok: true, skipped: true };
  let policy = null;
  try {
    const raw = await io.blobGet(policyKey);
    policy = JSON.parse(raw || '{}');
  } catch (err) {
    return { ok: false, reason: 'policy_unreadable' };
  }
  if (!policy || String(policy.loanId || '') !== loanId) {
    return { ok: false, reason: 'policy_mismatch' };
  }
  const now = new Date().toISOString();
  const approved = String(policy.state || '') === 'insured';
  const reason = approved ? '' : String(policy.reason || input.reason || 'rejected');
  const email = String(policy.borrowerEmail || row.borrowerEmail || '').trim();
  const number = String(policy.number || row.number || '');
  const artifactCode = String(policy.artifactCode || row.artifactCode || '');
  const update = approved ? {
    state: 'insured',
    reason: '',
    policyKey,
    policyCsvKey: String(policy.csvKey || ''),
    policyNo: String(policy.policyNo || ''),
    coverageCents: Number(policy.coverageCents || 0),
    premiumCents: Number(policy.premiumCents || 0),
    taxCents: Number(policy.taxCents || 0),
    totalCents: Number(policy.totalCents || 0),
    decidedAt: String(policy.decidedAt || now),
    updatedAt: now,
  } : {
    state: 'rejected',
    reason,
    policyKey,
    updatedAt: now,
  };
  const fenced = await io.updateWhere('Loan', { id: loanId, state: 'pending' }, update);
  if (!fenced || Number(fenced.updated) <= 0) return { ok: true, skipped: true };

  if (approved) {
    const existing = flRows(await io.find('InsurancePolicy', { where: { loanId }, limit: 1 }));
    if (existing.length === 0) {
      await io.insert('InsurancePolicy', {
        id: 'pol-' + loanId,
        loanId,
        number: 'POL-' + number,
        borrowerEmail: email,
        artifactCode,
        destinationCity: String(policy.destinationCity || row.destinationCity || ''),
        days: Number(policy.days || row.days || 0),
        distanceKm: Number(policy.distanceKm || row.distanceKm || 0),
        coverageCents: Number(policy.coverageCents || 0),
        premiumCents: Number(policy.premiumCents || 0),
        taxCents: Number(policy.taxCents || 0),
        totalCents: Number(policy.totalCents || 0),
        policyNo: String(policy.policyNo || ''),
        quoteNo: String(policy.quoteNo || ''),
        csvKey: String(policy.csvKey || ''),
        createdAt: now,
      });
    }
    await io.updateWhere('Artifact', { code: artifactCode }, {
      loans: { inc: 1 },
      insuredCents: { inc: Number(policy.coverageCents || 0) },
      updatedAt: now,
    });
    if (email) {
      await io.mailSend({
        from: 'loans@museum.test',
        to: email,
        subject: 'Loan insured: ' + number,
        text: 'Loan: ' + number + '\n'
          + 'Artifact: ' + artifactCode + ' -> ' + String(policy.destinationCity || row.destinationCity || '') + '\n'
          + 'Days: ' + Number(policy.days || row.days || 0) + '; distance: ' + Number(policy.distanceKm || row.distanceKm || 0) + ' km\n'
          + 'Coverage: ' + Number(policy.coverageCents || 0) + ' cents; premium: ' + Number(policy.premiumCents || 0)
          + '; tax: ' + Number(policy.taxCents || 0) + ' cents\n'
          + 'Total: ' + Number(policy.totalCents || 0) + ' cents; policy: ' + String(policy.policyNo || '') + '\n',
      });
    }
    return { ok: true, loanId, state: 'insured', totalCents: Number(policy.totalCents || 0) };
  }

  if (email) {
    await io.mailSend({
      from: 'loans@museum.test',
      to: email,
      subject: 'Loan rejected: ' + number,
      text: 'Loan: ' + number + '\nArtifact: ' + artifactCode + '\nReason: ' + reason + '\n',
    });
  }
  return { ok: true, loanId, state: 'rejected', reason };
}
