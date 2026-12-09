export async function application(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const applicationId = String(input.applicationId || '');
  const row = await io.fetch('Application', applicationId);
  if (!row) return { error: 'NotFound' };
  const roles = Array.isArray(actor.roles) ? actor.roles : [];
  const staff = actor.admin || roles.includes('clerk');
  if (String(row.applicantId) !== String(actor.id) && !staff) return { error: 'Forbidden' };
  return { result: row };
}
