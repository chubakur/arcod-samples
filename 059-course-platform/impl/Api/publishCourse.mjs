// A course becomes visible only when at least one lesson finished transcoding.
// The second publish is a no-op and keeps the row.
export async function publishCourse(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  if (!courseId) return { error: 'NotFound' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  if (course.instructorId !== actor.id && !actor.admin) return { error: 'Forbidden' };
  if (course.status === 'published') return { result: course };

  const ready = await io.count('Lesson', { where: { courseId, status: 'ready' } });
  if (!ready) return { error: 'Conflict' };

  await io.update('Course', courseId, { status: 'published' });
  return { result: Object.assign({}, course, { status: 'published' }) };
}
