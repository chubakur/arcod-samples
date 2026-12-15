function submitClaimView(row) {
  return {
    id: String(row.id),
    policyId: String(row.policyId),
    policyNo: String(row.policyNo),
    holderEmail: String(row.holderEmail),
    incidentDate: String(row.incidentDate),
    incidentType: String(row.incidentType),
    description: String(row.description),
    amountCents: Number(row.amountCents || 0),
    evidenceCount: Number(row.evidenceCount || 0),
    state: String(row.state),
    riskLevel: String(row.riskLevel || ''),
    riskScore: Number(row.riskScore || 0),
    riskFlags: String(row.riskFlags || ''),
    reserveCents: Number(row.reserveCents || 0),
    payableCents: Number(row.payableCents || 0),
    installments: Number(row.installments || 0),
    paidCents: Number(row.paidCents || 0),
    assessmentRef: String(row.assessmentRef || ''),
    paymentRef: String(row.paymentRef || ''),
    createdAt: String(row.createdAt),
    updatedAt: String(row.updatedAt),
  };
}

function submitRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function submitClaim(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('policyholder')) return { error: 'Forbidden' };
  const email = String(actor.email || '').trim().toLowerCase();
  const claimId = String(input.claimId || '');
  const row = await io.fetch('Claim', claimId);
  if (!row) return { error: 'NotFound' };
  if (String(row.holderEmail || '').toLowerCase() !== email) return { error: 'Forbidden' };
  if (String(row.state) !== 'draft') return { error: 'Conflict' };
  if (Number(row.evidenceCount || 0) < 1) return { error: 'Invalid' };
  const policy = await io.fetch('Policy', String(row.policyId));
  if (!policy) return { error: 'NotFound' };
  const history = submitRowsOf(await io.find('Claim', { where: { holderEmail: email }, limit: 200 }));
  const priorClaims = history.filter((item) => String(item.id) !== claimId && String(item.state) !== 'draft').length;
  const snapshot = {
    claimId,
    policyNo: String(policy.policyNo),
    holderEmail: email,
    incidentDate: String(row.incidentDate),
    incidentType: String(row.incidentType),
    description: String(row.description),
    amountCents: Number(row.amountCents || 0),
    coverageLimitCents: Number(policy.coverageLimitCents || 0),
    deductibleCents: Number(policy.deductibleCents || 0),
    evidenceCount: Number(row.evidenceCount || 0),
    evidenceKeys: Array.isArray(row.evidenceKeys) ? row.evidenceKeys.map(String) : [],
    priorClaims,
  };
  const snapshotKey = 'claims/' + claimId + '/snapshot.json';
  try {
    await io.blobPut(snapshotKey, JSON.stringify(snapshot), 'application/json');
  } catch (err) {
    return { error: 'Unavailable' };
  }
  const now = new Date().toISOString();
  await io.update('Claim', claimId, { state: 'screening', updatedAt: now });
  await io.queuePublish('claim_filed', { claimId, snapshotKey, requestedAt: now });
  return { result: submitClaimView({ ...row, state: 'screening', updatedAt: now }) };
}
