export async function board(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  if (!roles.includes('admin')) return { error: 'Forbidden' };
  const artifacts = await io.count('Artifact', { where: {} });
  const availableArtifacts = await io.count('Artifact', { where: { available: true } });
  const loans = await io.count('Loan', { where: {} });
  const insured = await io.count('Loan', { where: { state: 'insured' } });
  const rejected = await io.count('Loan', { where: { state: 'rejected' } });
  const policies = await io.count('InsurancePolicy', { where: {} });
  const coverageCents = await io.aggregate('InsurancePolicy', { field: 'coverageCents', op: 'sum', where: {} });
  const premiumCents = await io.aggregate('InsurancePolicy', { field: 'premiumCents', op: 'sum', where: {} });
  const taxCents = await io.aggregate('InsurancePolicy', { field: 'taxCents', op: 'sum', where: {} });
  const totalCents = await io.aggregate('InsurancePolicy', { field: 'totalCents', op: 'sum', where: {} });
  const allMetrics = await io.olapSelect('LoanMetric', {
    where: {},
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  const insuredMetrics = await io.olapSelect('LoanMetric', {
    where: { state: 'insured' },
    metrics: [{ name: 'n', op: 'count', field: 'id' }],
  });
  return {
    result: {
      artifacts: Number(artifacts || 0),
      availableArtifacts: Number(availableArtifacts || 0),
      loans: Number(loans || 0),
      insured: Number(insured || 0),
      rejected: Number(rejected || 0),
      policies: Number(policies || 0),
      coverageCents: Number(coverageCents || 0),
      premiumCents: Number(premiumCents || 0),
      taxCents: Number(taxCents || 0),
      totalCents: Number(totalCents || 0),
      metrics: Number(((allMetrics || [])[0] || {}).n || 0),
      insuredMetrics: Number(((insuredMetrics || [])[0] || {}).n || 0),
    },
  };
}
