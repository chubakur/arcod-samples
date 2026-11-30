// Consumer 2. Approved rows become one JSON object, the bytes go to S3, the
// bundle row is marked published and the owner gets a mail with the version.
// A redelivery after the status flip is a no-op.
export async function buildBundle(input, io) {
  const bundleId = String(input.bundleId || '');
  if (!bundleId) return { result: { skipped: true } };

  const bundle = await io.fetch('Bundle', bundleId);
  if (!bundle) return { result: { skipped: true } };
  if (bundle.status === 'published') return { result: { skipped: true } };

  const project = await io.fetch('Project', bundle.projectId);
  if (!project) return { result: { skipped: true } };

  const found = await io.find('Translation', {
    where: { projectId: bundle.projectId, status: 'approved' },
    limit: 1000,
  });
  const strings = {};
  for (const row of found.items || []) {
    strings[row.msgKey] = row.translatedText;
  }
  const document = {
    projectId: bundle.projectId,
    locale: project.targetLocale,
    version: Number(bundle.version),
    strings,
  };
  const text = JSON.stringify(document, null, 2) + '\n';
  const key = 'bundles/' + bundle.projectId + '/v' + bundle.version + '.json';
  await io.blobPutBytes(key, Buffer.from(text, 'utf8'), 'application/json');

  const publishedAt = new Date().toISOString();
  await io.update('Bundle', bundleId, {
    status: 'published',
    s3Key: key,
    publishedAt,
  });
  await io.mailSend({
    from: 'l10n@hub.test',
    to: project.ownerEmail,
    subject: 'Bundle v' + bundle.version + ' for ' + project.name + ' published',
    text: 'Project ' + project.name + ' published bundle v' + bundle.version + '.\n'
      + 'language: ' + project.targetLocale + '\n'
      + 'strings: ' + Object.keys(strings).length + '\n'
      + 'object: ' + key + '\n'
      + 'download: /v1/projects/' + project.id + '/bundles/' + bundle.version + '\n',
  });
  return { result: { published: true, key, strings: Object.keys(strings).length } };
}
