const CLAIM_TYPES = ['water', 'fire', 'theft', 'accident', 'other'];

function createClaimView(row) {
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

export async function createClaim(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('policyholder')) return { error: 'Forbidden' };
  const email = String(actor.email || '').trim().toLowerCase();
  const policyId = String(input.policyId || '');
  const policy = await io.fetch('Policy', policyId);
  if (!policy) return { error: 'NotFound' };
  if (String(policy.state) !== 'active') return { error: 'Conflict' };
  if (String(policy.holderEmail || '').toLowerCase() !== email) return { error: 'Forbidden' };
  const incidentDate = String(input.incidentDate || '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(incidentDate)) return { error: 'Invalid' };
  const incidentType = String(input.incidentType || '').trim().toLowerCase();
  if (!CLAIM_TYPES.includes(incidentType)) return { error: 'Invalid' };
  const description = String(input.description || '').trim();
  const amountCents = Number(input.amountCents);
  if (!description || !Number.isInteger(amountCents) || amountCents <= 0) return { error: 'Invalid' };
  const now = new Date().toISOString();
  const claim = {
    id: await io.new(),
    policyId,
    policyNo: String(policy.policyNo),
    holderEmail: email,
    incidentDate,
    incidentType,
    description,
    amountCents,
    evidenceKeys: [],
    evidenceCount: 0,
    state: 'draft',
    riskLevel: '',
    riskScore: 0,
    riskFlags: '',
    reserveCents: 0,
    payableCents: 0,
    installments: 0,
    paidCents: 0,
    assessmentRef: '',
    paymentRef: '',
    createdAt: now,
    updatedAt: now,
  };
  await io.insert('Claim', claim);
  return { result: createClaimView(claim) };
}
