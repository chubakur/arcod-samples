// Python wrote the CSV to S3; the door only reads it back as a file.
export async function downloadEvidence(input, io) {
  const actor = await io.actor();
  if (!actor) return { error: 'Unauthorized' };
  const declaration = await io.fetch('Declaration', String(input.declarationId || ''));
  if (!declaration) return { error: 'NotFound' };
  if (declaration.brokerId !== actor.id) return { error: 'Forbidden' };
  const bytes = await io.blobGetBytes('evidence/' + declaration.id + '.csv');
  if (!bytes) return { error: 'Conflict' };
  return { result: bytes };
}
