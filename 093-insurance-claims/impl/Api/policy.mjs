function policyPolicyView(row) {
  return {
    id: String(row.id),
    policyNo: String(row.policyNo),
    holderEmail: String(row.holderEmail),
    product: String(row.product),
    coverageLimitCents: Number(row.coverageLimitCents || 0),
    deductibleCents: Number(row.deductibleCents || 0),
    premiumCents: Number(row.premiumCents || 0),
    state: String(row.state),
    createdAt: String(row.createdAt),
  };
}

export async function policy(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const row = await io.fetch('Policy', String(input.policyId || ''));
  if (!row) return { error: 'NotFound' };
  const email = String(actor.email || '').trim().toLowerCase();
  if (roles.includes('policyholder') && !roles.includes('adjuster') && !roles.includes('auditor')) {
    if (email !== String(row.holderEmail || '').toLowerCase()) return { error: 'Forbidden' };
  }
  return { result: policyPolicyView(row) };
}
