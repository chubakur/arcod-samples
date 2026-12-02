// The patch the Go engine wrote. The object was stored under "objects/" (the
// prefix the Node blob client always uses), so blobGetBytes finds it without
// the Go-side prefix trick: the address in the row is the Node address.
export async function patchFile(input, io) {
  const actor = await io.actor();
  const pullId = String(input.pullId || '');
  const pull = await io.fetch('PullRequest', pullId);
  if (!pull) return { error: 'NotFound' };
  const repo = await io.fetch('Repo', pull.repoId);
  if (!repo || repo.ownerId !== actor.id) return { error: 'Forbidden' };
  if (!pull.patchKey) return { error: 'Unavailable' };
  const bytes = await io.blobGetBytes(pull.patchKey);
  return { result: Buffer.from(bytes) };
}
