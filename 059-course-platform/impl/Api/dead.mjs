// Dead letters across the three topics. An empty list means every consumer
// spent no retries during the run.
export async function dead(input, io) {
  const rows = [];
  for (const topic of ['videos', 'progress', 'certificates']) {
    const items = await io.queueDead(topic);
    for (const item of items || []) {
      const payload = item && item.payload ? item.payload : {};
      const label = payload.lessonId || payload.certificateId || payload.studentId || payload;
      rows.push(topic + ' ' + String(label) + ' :: ' + String((item && item.lastError) || 'unknown'));
    }
  }
  return { result: rows };
}
