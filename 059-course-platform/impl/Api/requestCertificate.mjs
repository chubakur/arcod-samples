// The gate is cross-runtime: the lesson count is SQL, but the completed count
// comes from the Go service's kv counter, and at least one passed attempt is
// required. Issuing is asynchronous (S3 bytes + letter in a consumer).
export async function requestCertificate(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  if (!courseId) return { error: 'NotFound' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };

  const enrolled = await io.find('Enrollment', {
    where: { courseId, studentId: actor.id },
    limit: 1,
  });
  const enrollment = (enrolled.items || [])[0];
  if (!enrollment) return { error: 'Forbidden' };

  const issued = await io.find('Certificate', {
    where: { courseId, studentId: actor.id },
    limit: 1,
  });
  const existing = (issued.items || [])[0];
  if (existing) return { result: existing, status: 'existed' };

  const readyStatus = 'ready';
  const lessons = await io.count('Lesson', { where: { courseId, status: readyStatus } });
  if (!lessons) return { error: 'Conflict' };

  const live = await io.remote('ProgressApi', 'progressStats', {
    courseId,
    studentId: actor.id,
  });
  if (!live || live.status !== 200 || !live.body) {
    throw new Error('progress service answered ' + (live ? live.status : 0));
  }
  const completed = Number(live.body.completed || 0);
  if (completed < lessons) return { error: 'Conflict' };

  const passed = await io.count('QuizAttempt', {
    where: { courseId, studentId: actor.id, passed: true },
  });
  if (!passed) return { error: 'Conflict' };

  const id = await io.new();
  const certificate = {
    id,
    courseId,
    studentId: actor.id,
    studentEmail: enrollment.studentEmail,
    serial: 'CERT-' + id.replace(/-/g, '').slice(0, 10).toUpperCase(),
    s3Key: '',
    createdAt: new Date().toISOString(),
    issuedAt: null,
  };
  certificate.status = 'queued';
  await io.insert('Certificate', certificate);
  await io.queuePublish('certificates', { certificateId: id });
  return { result: certificate };
}
