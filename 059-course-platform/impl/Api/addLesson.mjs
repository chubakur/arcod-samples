// The edge stores the upload in S3 and queues only the lesson id; the video
// itself never travels through the broker. The consumer probes it and flips
// the row to ready.
export async function addLesson(input, io) {
  const actor = await io.actor();
  const courseId = String(input.courseId || '');
  const title = String(input.title || '').trim();
  const position = Number(input.position || 0);
  const video = String(input.video || '');

  if (!courseId) return { error: 'NotFound' };
  if (title.length < 2 || title.length > 120) return { error: 'Invalid' };
  if (!Number.isInteger(position) || position < 1 || position > 200) return { error: 'Invalid' };
  if (video.length < 32 || video.length > 200000) return { error: 'Invalid' };

  const course = await io.fetch('Course', courseId);
  if (!course) return { error: 'NotFound' };
  if (course.instructorId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const lessonId = await io.new();
  const videoKey = 'videos/' + courseId + '/' + lessonId + '.mp4';
  await io.blobPutBytes(videoKey, Buffer.from(video, 'utf8'), 'video/mp4');

  const lesson = {
    id: lessonId,
    courseId,
    title,
    position,
    videoKey,
    durationSec: 0,
    createdAt: new Date().toISOString(),
    readyAt: null,
  };
  lesson.status = 'processing';
  await io.insert('Lesson', lesson);
  await io.queuePublish('videos', { lessonId });
  return { result: lesson };
}
