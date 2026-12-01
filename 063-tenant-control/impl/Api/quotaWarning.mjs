// The meter publishes one warning per metric per month; the consumer only
// writes the letter. A tenant that vanished is a no-op, not a dead letter.
export async function quotaWarning(input, io) {
  const tenantId = String(input.tenantId || '');
  const metric = String(input.metric || '');
  const used = Number(input.used || 0);
  const limit = Number(input.limit || 0);
  if (!tenantId || !metric) return { result: { skipped: true } };

  const tenant = await io.fetch('Tenant', tenantId);
  if (!tenant) return { result: { skipped: true } };

  await io.mailSend({
    from: 'control@tenants.test',
    to: tenant.ownerEmail,
    subject: 'Quota warning for ' + tenant.name,
    text: 'Tenant ' + tenant.slug + ' passed its ' + metric + ' quota.\n'
      + 'used:  ' + used + '\n'
      + 'limit: ' + limit + '\n',
  });
  return { result: { sent: true } };
}
