// The student's own enrolments, newest first.
export async function myEnrollments(input, io) {
  const actor = await io.actor();
  const found = await io.find('Enrollment', {
    where: { studentId: actor.id },
    order: 'createdAt desc',
    limit: 100,
  });
  return { result: found.items || [] };
}
