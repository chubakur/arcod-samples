// The blinded view: the arm is not in this shape at all.
export async function subject(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const subjectId = String(input.subjectId || '');
  if (!subjectId) return { error: 'NotFound' };
  const row = await io.fetch('Subject', subjectId);
  if (!row) return { error: 'NotFound' };
  return {
    result: {
      id: String(row.id),
      trialId: String(row.trialId),
      site: String(row.site),
      code: String(row.code),
      initials: String(row.initials),
      kit: String(row.kit || ''),
      status: String(row.status),
      createdAt: String(row.createdAt),
      enrolledAt: row.enrolledAt == null ? null : String(row.enrolledAt),
    },
  };
}
