// The Python verdict becomes durable state and one letter. A re-delivered
// message sees a pull that already left "diffing" and writes nothing.
const FIN_NL = String.fromCharCode(10);

export async function finalize(input, io) {
  const prId = String(input.prId || '');
  const verdict = String(input.verdict || '');
  const pull = await io.fetch('PullRequest', prId);
  if (!pull) return { result: { skipped: true } };
  if (pull.phase !== 'diffing') return { result: { skipped: true } };
  if (verdict !== 'pass' && verdict !== 'warn' && verdict !== 'blocked') {
    throw new Error('reviewer sent verdict ' + verdict);
  }

  const patchKey = String(input.patchKey || '');
  const phase = verdict === 'blocked' ? 'blocked' : 'reviewed';
  await io.update('PullRequest', prId, {
    phase,
    verdict,
    riskScore: Number(input.score || 0),
    notes: String(input.notes || ''),
    additions: Number(input.additions || 0),
    deletions: Number(input.deletions || 0),
    filesChanged: Number(input.filesChanged || 0),
    patchKey,
    updatedAt: new Date().toISOString(),
  });

  await io.mailSend({
    from: 'forge@codeforge.test',
    to: pull.authorEmail,
    subject: 'Review ' + verdict + ': #' + pull.number + ' ' + pull.title,
    text: 'Pull request #' + pull.number + ' "' + pull.title + '"' + FIN_NL
      + 'Branches: ' + pull.sourceBranch + ' -> ' + pull.targetBranch + FIN_NL
      + 'Verdict: ' + verdict + ' (risk ' + Number(input.score || 0) + '/100)' + FIN_NL
      + 'Changes: +' + Number(input.additions || 0) + ' -' + Number(input.deletions || 0)
      + ' in ' + Number(input.filesChanged || 0) + ' files' + FIN_NL
      + 'Notes: ' + String(input.notes || '') + FIN_NL
      + 'Patch: ' + patchKey + FIN_NL,
  });
  return { result: { phase, verdict } };
}
