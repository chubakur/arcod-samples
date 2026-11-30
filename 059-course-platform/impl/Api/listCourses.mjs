// The public catalogue is only the published courses, newest first.
export async function listCourses(input, io) {
  const found = await io.find('Course', {
    where: { status: 'published' },
    order: 'createdAt desc',
    limit: 100,
  });
  return { result: found.items || [] };
}
