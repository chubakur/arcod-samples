function claimClaimView(row) {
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

export async function claim(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const row = await io.fetch('Claim', String(input.claimId || ''));
  if (!row) return { error: 'NotFound' };
  if (roles.includes('policyholder') && !roles.includes('adjuster') && !roles.includes('auditor')) {
    const email = String(actor.email || '').trim().toLowerCase();
    if (email !== String(row.holderEmail || '').toLowerCase()) return { error: 'Forbidden' };
  }
  return { result: claimClaimView(row) };
}
