// Import is owner-only. The CSV is archived in S3 and the same text travels to
// the Go splitter through the queue: Go owns the split and the word count, the
// edge owns the archive and the job row.
export async function importCsv(input, io) {
  const actor = await io.actor();
  const projectId = String(input.projectId || '');
  const clientKey = String(input.key || '').trim();
  const csv = String(input.csv || '');

  if (!projectId) return { error: 'NotFound' };
  if (!/^[A-Za-z0-9._-]{1,64}$/.test(clientKey)) return { error: 'Invalid' };
  if (csv.length < 8 || csv.length > 200000) return { error: 'Invalid' };
  if (!csv.includes('\n') || !csv.includes(',')) return { error: 'Invalid' };

  const project = await io.fetch('Project', projectId);
  if (!project) return { error: 'NotFound' };
  if (project.ownerId !== actor.id && !actor.admin) return { error: 'Forbidden' };

  const importId = await io.new();
  const s3Key = 'imports/' + projectId + '/' + importId + '.csv';
  await io.blobPutBytes(s3Key, Buffer.from(csv, 'utf8'), 'text/csv');

  const job = {
    id: importId,
    projectId,
    s3Key,
    rows: 0,
    words: 0,
    createdAt: new Date().toISOString(),
    completedAt: null,
  };
  job.status = 'queued';
  await io.insert('ImportJob', job);
  await io.queuePublish('imports', {
    importId,
    projectId,
    locale: project.sourceLocale,
    csv,
  });
  return { result: job };
}
