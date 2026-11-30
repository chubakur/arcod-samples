// A student marks a ready lesson complete. The SQL row is durable; the same
// event makes the Go consumer bump the live counter. A replay returns the
// stored row with 200 and publishes nothing.
export async function completeLesson(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  const lessonId = String(input.lessonId || '');
  if (!courseId || !lessonId) return { error: 'NotFound' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  const lesson = await io.fetch('Lesson', lessonId);
  if (!lesson || lesson.courseId !== courseId) return { error: 'NotFound' };

  const enrolled = await io.find('Enrollment', {
    where: { courseId, studentId: actor.id },
    limit: 1,
  });
  if (!(enrolled.items || []).length) return { error: 'Forbidden' };
  if (lesson.status !== 'ready') return { error: 'Conflict' };

  const found = await io.find('LessonProgress', {
    where: { lessonId, studentId: actor.id },
    limit: 1,
  });
  const existing = (found.items || [])[0];
  if (existing) return { result: existing, status: 'existed' };

  const progress = {
    id: await io.new(),
    courseId,
    lessonId,
    studentId: actor.id,
    completedAt: new Date().toISOString(),
  };
  progress.status = 'completed';
  await io.insert('LessonProgress', progress);
  await io.queuePublish('progress', {
    courseId,
    studentId: actor.id,
    lessonId,
  });
  return { result: progress };
}
