// The answer key stays in the database and is never returned to a client; the
// Python grader receives it over the internal endpoint on submit.
export async function addQuiz(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  const lessonId = String(input.lessonId || '');
  const answers = Array.isArray(input.answers) ? input.answers.map((value) => String(value).trim()) : [];
  const passScore = Number(input.passScore || 0);

  if (!courseId || !lessonId) return { error: 'NotFound' };
  if (answers.length < 1 || answers.length > 20) return { error: 'Invalid' };
  if (answers.some((value) => !value || value.length > 200)) return { error: 'Invalid' };
  if (!Number.isInteger(passScore) || passScore < 1 || passScore > 100) return { error: 'Invalid' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  const lesson = await io.fetch('Lesson', lessonId);
  if (!lesson || lesson.courseId !== courseId) return { error: 'NotFound' };
  if (course.instructorId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const found = await io.find('Quiz', { where: { lessonId }, limit: 1 });
  if ((found.items || []).length) return { error: 'Conflict' };

  const quiz = {
    id: await io.new(),
    courseId,
    lessonId,
    answerKey: answers,
    passScore,
    createdAt: new Date().toISOString(),
  };
  await io.insert('Quiz', quiz);
  return { result: quiz };
}
