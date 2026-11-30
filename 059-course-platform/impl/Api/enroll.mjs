// Enrolment is idempotent: the unique (courseId, studentId) pair makes a replay
// return the same row with 200, and only the first call sends a letter.
export async function enroll(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  const studentEmail = String(input.studentEmail || '').trim().toLowerCase();
  if (!courseId) return { error: 'NotFound' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  if (course.status !== 'published') return { error: 'Conflict' };

  const found = await io.find('Enrollment', {
    where: { courseId, studentId: actor.id },
    limit: 1,
  });
  const existing = (found.items || [])[0];
  if (existing) return { result: existing, status: 'existed' };

  const enrollment = {
    id: await io.new(),
    courseId,
    studentId: actor.id,
    studentEmail,
    createdAt: new Date().toISOString(),
  };
  enrollment.status = 'active';
  await io.insert('Enrollment', enrollment);
  await io.mailSend({
    from: 'academy@courses.test',
    to: studentEmail,
    subject: 'You joined ' + course.title,
    text: 'Welcome to ' + course.title + '.\n'
      + 'Lessons: /v1/courses/' + course.id + '/lessons\n'
      + 'Your student id: ' + actor.id + '\n',
  });
  return { result: enrollment };
}
