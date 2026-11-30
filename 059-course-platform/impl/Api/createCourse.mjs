// Any authenticated user can teach. The actor becomes the instructor; the
// email is the address the transcoder and certificate letters go to.
export async function createCourse(input, io) {
  const actor = await io.actor();
  const title = String(input.title || '').trim();
  const summary = String(input.summary || '').trim();
  const instructorEmail = String(input.instructorEmail || '').trim().toLowerCase();
  const priceCents = Number(input.priceCents || 0);

  if (title.length < 3 || title.length > 120) return { error: 'Invalid' };
  if (summary.length > 1000) return { error: 'Invalid' };
  if (!Number.isInteger(priceCents) || priceCents < 0 || priceCents > 1000000) return { error: 'Invalid' };
  if (!instructorEmail) return { error: 'Invalid' };

  const course = {
    id: await io.new(),
    instructorId: actor.id,
    instructorEmail,
    title,
    summary,
    priceCents,
    createdAt: new Date().toISOString(),
  };
  course.status = 'draft';
  await io.insert('Course', course);
  return { result: course };
}
