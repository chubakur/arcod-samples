function createPolicyView(row) {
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

function createPolicyRowsOf(found) {
  return Array.isArray(found) ? found : ((found && found.items) || []);
}

export async function createPolicy(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('adjuster')) return { error: 'Forbidden' };
  const policyNo = String(input.policyNo || '').trim();
  const holderEmail = String(input.holderEmail || '').trim().toLowerCase();
  const product = String(input.product || '').trim();
  const limit = Number(input.coverageLimitCents);
  const deductible = Number(input.deductibleCents);
  const premium = Number(input.premiumCents);
  if (!policyNo || !holderEmail || !product) return { error: 'Invalid' };
  if (!Number.isInteger(limit) || limit <= 0) return { error: 'Invalid' };
  if (!Number.isInteger(deductible) || deductible < 0 || deductible >= limit) return { error: 'Invalid' };
  if (!Number.isInteger(premium) || premium < 0) return { error: 'Invalid' };
  const existing = createPolicyRowsOf(await io.find('Policy', { where: { policyNo }, limit: 1 }));
  if (existing.length > 0) return { error: 'Conflict' };
  const policy = {
    id: await io.new(),
    policyNo,
    holderEmail,
    product,
    coverageLimitCents: limit,
    deductibleCents: deductible,
    premiumCents: premium,
    state: 'active',
    createdAt: new Date().toISOString(),
  };
  await io.insert('Policy', policy);
  return { result: createPolicyView(policy) };
}
