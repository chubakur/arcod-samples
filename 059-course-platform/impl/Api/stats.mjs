// Instructor dashboard: counts as database questions, not full scans.
export async function stats(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  if (!courseId) return { error: 'NotFound' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  if (course.instructorId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const lessons = await io.count('Lesson', { where: { courseId } });
  const enrollments = await io.count('Enrollment', { where: { courseId } });
  const completions = await io.count('LessonProgress', { where: { courseId } });
  const certificates = await io.count('Certificate', { where: { courseId, status: 'issued' } });
  return { result: { lessons, enrollments, completions, certificates } };
}
