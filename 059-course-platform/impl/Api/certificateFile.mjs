// The issued certificate is served to its student or the course instructor as
// the exact JSON bytes from S3, with a download name. A queued row is 409.
export async function certificateFile(input, io) {
  const actor = await io.actor();
  const certificateId = String(input.certificateId || '');
  if (!certificateId) return { error: 'NotFound' };

  const certificate = await io.fetch('Certificate', certificateId);
  if (!certificate) return { error: 'NotFound' };
  if (certificate.status !== 'issued' || !certificate.s3Key) return { error: 'Conflict' };

  if (certificate.studentId !== actor.id && !actor.admin) {
    const course = await io.fetch('Course', certificate.courseId);
    if (!course || course.instructorId !== actor.id) return { error: 'Forbidden' };
  }

  const bytes = await io.blobGetBytes(certificate.s3Key);
  if (!bytes) return { error: 'NotFound' };
  return { result: bytes };
}
