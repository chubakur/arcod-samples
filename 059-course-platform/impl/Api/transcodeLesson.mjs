// Consumer 1. The bytes come from S3, the probe comes from the vendor, the
// manifest goes back to S3 and the lesson flips to ready. A redelivery of a
// ready lesson is a no-op, so a broker replay cannot mail twice.
export async function transcodeLesson(input, io) {
  const lessonId = String(input.lessonId || '');
  if (!lessonId) return { result: { skipped: true } };

  const lesson = await io.fetch('Lesson', lessonId);
  if (!lesson) return { result: { skipped: true } };
  if (lesson.status === 'ready') return { result: { skipped: true } };

  const course = await io.fetch('Course', lesson.courseId);
  if (!course) return { result: { skipped: true } };

  const bytes = await io.blobGetBytes(lesson.videoKey);
  if (!bytes) throw new Error('video object missing: ' + lesson.videoKey);

  const reply = await io.remote('TranscoderApi', 'inspect', {
    sizeBytes: bytes.length,
    name: lesson.videoKey,
  });
  if (!reply || reply.status !== 200 || !reply.body) {
    throw new Error('transcoder answered ' + (reply ? reply.status : 0));
  }
  const body = reply.body;
  const durationSec = Number(body.durationSec || 0);
  if (durationSec < 1) throw new Error('transcoder returned no duration');

  const manifest = {
    lessonId: lesson.id,
    courseId: lesson.courseId,
    durationSec,
    rendition: String(body.rendition || ''),
    checksum: String(body.checksum || ''),
    source: lesson.videoKey,
  };
  const manifestKey = 'renditions/' + lesson.courseId + '/' + lesson.id + '.json';
  const text = JSON.stringify(manifest, null, 2) + '\n';
  await io.blobPutBytes(manifestKey, Buffer.from(text, 'utf8'), 'application/json');

  const readyAt = new Date().toISOString();
  await io.update('Lesson', lesson.id, {
    status: 'ready',
    durationSec,
    readyAt,
  });
  await io.mailSend({
    from: 'studio@courses.test',
    to: course.instructorEmail,
    subject: 'Lesson ready: ' + lesson.title,
    text: 'Lesson ' + lesson.title + ' is ready.\n'
      + 'duration: ' + durationSec + 's\n'
      + 'rendition: ' + manifest.rendition + '\n'
      + 'manifest: ' + manifestKey + '\n',
  });
  return { result: { ready: true, durationSec, checksum: manifest.checksum } };
}
