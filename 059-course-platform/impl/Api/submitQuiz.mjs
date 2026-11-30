// The edge does not compare answers: it hands the submitted list and the hidden
// key to the Python grader and stores the answer. Enrolment is required.
export async function submitQuiz(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  const lessonId = String(input.lessonId || '');
  const answers = Array.isArray(input.answers) ? input.answers.map((value) => String(value || '')) : [];

  if (!courseId || !lessonId) return { error: 'NotFound' };
  if (answers.length < 1 || answers.length > 20) return { error: 'Invalid' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  const lesson = await io.fetch('Lesson', lessonId);
  if (!lesson || lesson.courseId !== courseId) return { error: 'NotFound' };
  if (lesson.status !== 'ready') return { error: 'Conflict' };

  const enrolled = await io.find('Enrollment', {
    where: { courseId, studentId: actor.id },
    limit: 1,
  });
  if (!(enrolled.items || []).length) return { error: 'Forbidden' };

  const found = await io.find('Quiz', { where: { lessonId }, limit: 1 });
  const quiz = (found.items || [])[0];
  if (!quiz) return { error: 'NotFound' };

  const reply = await io.remote('GraderApi', 'grade', {
    answers,
    key: quiz.answerKey || [],
    passScore: quiz.passScore,
  });
  if (!reply || reply.status !== 200 || !reply.body) {
    throw new Error('grader answered ' + (reply ? reply.status : 0));
  }
  const body = reply.body;
  const attempt = {
    id: await io.new(),
    courseId,
    lessonId,
    studentId: actor.id,
    score: Number(body.score || 0),
    correct: Number(body.correct || 0),
    total: Number(body.total || 0),
    passed: Boolean(body.passed),
    createdAt: new Date().toISOString(),
  };
  await io.insert('QuizAttempt', attempt);
  return { result: attempt };
}
