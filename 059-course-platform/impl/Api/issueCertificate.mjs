// Consumer 2. The certificate JSON goes to S3, the row flips to issued and the
// student gets a letter with the serial. A redelivery after the flip is a no-op.
export async function issueCertificate(input, io) {
  const certificateId = String(input.certificateId || '');
  if (!certificateId) return { result: { skipped: true } };

  const certificate = await io.fetch('Certificate', certificateId);
  if (!certificate) return { result: { skipped: true } };
  if (certificate.status === 'issued') return { result: { skipped: true } };

  const course = await io.fetch('Course', certificate.courseId);
  if (!course) return { result: { skipped: true } };

  const issuedAt = new Date().toISOString();
  const document = {
    serial: certificate.serial,
    courseId: certificate.courseId,
    courseTitle: course.title,
    studentId: certificate.studentId,
    studentEmail: certificate.studentEmail,
    issuedAt,
  };
  const key = 'certificates/' + certificate.courseId + '/' + certificate.id + '.json';
  const text = JSON.stringify(document, null, 2) + '\n';
  await io.blobPutBytes(key, Buffer.from(text, 'utf8'), 'application/json');

  await io.update('Certificate', certificate.id, {
    status: 'issued',
    s3Key: key,
    issuedAt,
  });
  await io.mailSend({
    from: 'academy@courses.test',
    to: certificate.studentEmail,
    subject: 'Certificate ' + certificate.serial + ' issued',
    text: 'Your certificate for ' + course.title + ' is issued.\n'
      + 'serial: ' + certificate.serial + '\n'
      + 'object: ' + key + '\n'
      + 'download: /v1/certificates/' + certificate.id + '/file\n',
  });
  return { result: { issued: true, key } };
}
