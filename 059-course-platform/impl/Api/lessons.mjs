// Lesson metadata is public for a published course; the video bytes and the
// answer key are not.
export async function lessons(input, io) {
  const courseId = String(input.courseId || '');
  if (!courseId) return { error: 'Invalid' };
  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  const found = await io.find('Lesson', {
    where: { courseId },
    order: 'position asc',
    limit: 100,
  });
  return { result: found.items || [] };
}
